import Foundation
import Speech
import AVFoundation
import CoreMedia

/// Live captions with `SFSpeechRecognizer`, on-device only. A request is replaced
/// shortly before the ~1 minute limit. The replacement starts from the last two seconds
/// of audio, so no word falls into the gap, and the old request is cut a second before
/// its end, so a word clipped by `endAudio` is never kept. `LiveCaptionStitcher` removes
/// whatever both requests heard.
final class SFSpeechCaptionEngine: @unchecked Sendable {
    /// One recognition request in the rotation, with its audio offset, cutoff and results held for stitching.
    private final class Slot {
        let id: Int
        let startOffset: TimeInterval
        let request: SFSpeechAudioBufferRecognitionRequest
        var task: SFSpeechRecognitionTask?
        var fed: TimeInterval = 0
        /// Recording time at which `endAudio` was sent. Nil while the slot still receives audio.
        var endedAt: TimeInterval?
        /// Words ending after this time are left to the next slot.
        var cutoff: TimeInterval?
        var finished = false
        var lastOpen: [CaptionWord] = []
        var heldFinals: [[CaptionWord]] = []
        var heldOpen: [CaptionWord]?

        init(id: Int, startOffset: TimeInterval, request: SFSpeechAudioBufferRecognitionRequest) {
            self.id = id
            self.startOffset = startOffset
            self.request = request
        }
    }

    /// A recent audio buffer kept so a replacement request can replay the last seconds.
    private struct RingEntry {
        let buffer: AVAudioPCMBuffer
        let duration: TimeInterval
    }

    private let recognizer: SFSpeechRecognizer
    private let contextualStrings: [String]
    private let assembler: any CaptionResultSink
    private let rotateAfter: TimeInterval
    private let replaySeconds: TimeInterval
    private let handoverMargin: TimeInterval
    private let finalWaitSeconds: TimeInterval = 3.0

    private let lock = NSLock()
    private var slots: [Slot] = []
    private var ring: [RingEntry] = []
    private var ringDuration: TimeInterval = 0
    private var nextSlotID = 0
    private var clock: TimeInterval = 0
    private var lastSlotCreatedAt = Date.distantPast
    private var consecutiveFailures = 0
    private var fatalMessage: String?

    init(recognizer: SFSpeechRecognizer, contextualStrings: [String], assembler: any CaptionResultSink,
         rotateAfter: TimeInterval = 50, replaySeconds: TimeInterval = 2, handoverMargin: TimeInterval = 1) {
        self.recognizer = recognizer
        self.contextualStrings = contextualStrings
        self.assembler = assembler
        self.rotateAfter = rotateAfter
        self.replaySeconds = replaySeconds
        self.handoverMargin = handoverMargin
    }

    /// Consumes `audio` until it ends, then waits briefly for the last final result.
    func run(audio: AsyncStream<AVAudioPCMBuffer>, startOffset: TimeInterval) async throws {
        assembler.setAutoCommit(.captions)
        setClock(startOffset)

        for await buffer in audio {
            if Task.isCancelled { break }
            feed(buffer)
            if failureMessage != nil { break }
        }
        endAllAudio()
        for _ in 0..<30 {
            if hasNoSlots { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        discardRemainingSlots()

        if let message = failureMessage {
            throw SpeechTranscriptionError.recognitionRequestFailed(message)
        }
    }

    // MARK: Locked accessors (synchronous so they are safe to call from async code)

    private func setClock(_ value: TimeInterval) {
        lock.lock()
        clock = value
        lock.unlock()
    }

    private var failureMessage: String? {
        lock.lock()
        defer { lock.unlock() }
        return fatalMessage
    }

    private var hasNoSlots: Bool {
        lock.lock()
        defer { lock.unlock() }
        return slots.isEmpty
    }

    // MARK: Feeding

    private func feed(_ buffer: AVAudioPCMBuffer) {
        let rate = buffer.format.sampleRate
        guard rate > 0 else { return }
        let duration = Double(buffer.frameLength) / rate
        var abandoned: [Slot] = []

        lock.lock()
        // A request that never delivered its final result must not hold back its successor.
        if slots.count > 1, let first = slots.first, let endedAt = first.endedAt, clock - endedAt > finalWaitSeconds {
            commitLastOpen(of: first)
            abandoned.append(first)
            slots.removeFirst()
            promoteLocked()
        }

        if slots.isEmpty, Date().timeIntervalSince(lastSlotCreatedAt) >= 0.4 {
            slots.append(makeSlotLocked())
        }

        for slot in slots where slot.endedAt == nil {
            slot.request.append(buffer)
            slot.fed += duration
        }
        clock += duration
        ring.append(RingEntry(buffer: buffer, duration: duration))
        ringDuration += duration
        while ring.count > 1, ringDuration - ring[0].duration >= replaySeconds {
            ringDuration -= ring[0].duration
            ring.removeFirst()
        }

        if slots.count == 1, let current = slots.first, current.endedAt == nil, current.fed >= rotateAfter {
            current.request.endAudio()
            current.endedAt = clock
            current.cutoff = clock - handoverMargin
            slots.append(makeSlotLocked())
        }
        lock.unlock()

        for slot in abandoned { slot.task?.cancel() }
    }

    /// Must be called with `lock` held.
    private func makeSlotLocked() -> Slot {
        let id = nextSlotID
        nextSlotID += 1
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        // Privacy: the app is local-only. The caller only builds this engine when the
        // recognizer supports on-device recognition.
        request.requiresOnDeviceRecognition = true
        if !contextualStrings.isEmpty {
            request.contextualStrings = contextualStrings
        }

        let startOffset = clock - ringDuration
        let slot = Slot(id: id, startOffset: startOffset, request: request)
        for entry in ring {
            request.append(entry.buffer)
        }
        slot.fed = ringDuration
        slot.task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            self?.receive(slotID: id, result: result, error: error)
        }
        lastSlotCreatedAt = Date()
        return slot
    }

    // MARK: Results

    private func receive(slotID: Int, result: SFSpeechRecognitionResult?, error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        guard let index = slots.firstIndex(where: { $0.id == slotID }) else { return }
        let slot = slots[index]

        var words: [CaptionWord] = []
        if let result {
            words = result.bestTranscription.segments.map { segment in
                CaptionWord(text: segment.substring,
                            start: slot.startOffset + segment.timestamp,
                            end: slot.startOffset + segment.timestamp + segment.duration,
                            confidence: segment.confidence)
            }
        }
        let isFinal = result?.isFinal ?? false
        let finishing = isFinal || error != nil

        if !words.isEmpty {
            consecutiveFailures = 0
        } else if let error, !Self.isBenign(error) {
            consecutiveFailures += 1
            if consecutiveFailures >= 8 {
                fatalMessage = error.localizedDescription
            }
        }

        if !finishing {
            slot.lastOpen = words
            if index == 0 {
                assembler.updateOpen(Self.apply(cutoff: slot.cutoff, to: words))
            } else {
                slot.heldOpen = words
            }
            return
        }

        let finalWords = isFinal ? words : slot.lastOpen
        if index == 0 {
            assembler.commit(Self.apply(cutoff: slot.cutoff, to: finalWords))
            slot.finished = true
            slots.removeFirst()
            promoteLocked()
        } else {
            slot.heldFinals.append(finalWords)
            slot.heldOpen = nil
            slot.finished = true
        }
    }

    /// Releases what a successor slot produced while it waited behind the primary one.
    /// Must be called with `lock` held.
    private func promoteLocked() {
        while let first = slots.first {
            for batch in first.heldFinals {
                assembler.commit(Self.apply(cutoff: first.cutoff, to: batch))
            }
            first.heldFinals = []
            if first.finished {
                slots.removeFirst()
                continue
            }
            if let open = first.heldOpen {
                assembler.updateOpen(Self.apply(cutoff: first.cutoff, to: open))
                first.heldOpen = nil
            }
            break
        }
    }

    /// Must be called with `lock` held.
    private func commitLastOpen(of slot: Slot) {
        let words = Self.apply(cutoff: slot.cutoff, to: slot.lastOpen)
        if !words.isEmpty { assembler.commit(words) }
    }

    private static func apply(cutoff: TimeInterval?, to words: [CaptionWord]) -> [CaptionWord] {
        guard let cutoff else { return words }
        return words.filter { $0.end <= cutoff }
    }

    /// "No speech detected", "retry" and "request cancelled" are normal during silence or restarts.
    private static func isBenign(_ error: Error) -> Bool {
        let code = (error as NSError).code
        return code == 1110 || code == 203 || code == 216 || code == 301
    }

    // MARK: Shutdown

    /// Tells every open request that no more audio is coming so it delivers its final result.
    private func endAllAudio() {
        lock.lock()
        for slot in slots where slot.endedAt == nil {
            slot.request.endAudio()
            slot.endedAt = clock
        }
        lock.unlock()
    }

    /// Keeps the last partial text of requests that never finalized, then cancels them.
    private func discardRemainingSlots() {
        lock.lock()
        let remaining = slots
        for slot in remaining {
            commitLastOpen(of: slot)
        }
        slots.removeAll()
        lock.unlock()
        for slot in remaining { slot.task?.cancel() }
    }
}
