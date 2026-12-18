import Foundation
import Speech
import AVFoundation
import CoreMedia

// MARK: - Shared plumbing

/// Carries the recorder's buffer stream into a detached task. `AVAudioPCMBuffer` is not
/// `Sendable`; the recorder hands out private copies, so crossing tasks is safe.
struct CaptionAudioSource: @unchecked Sendable {
    let stream: AsyncStream<AVAudioPCMBuffer>
}

/// Fans the recorder stream out to the active caption engines, and counts delivered audio so
/// every engine reports times relative to recording start. Each consumer uses its own slot
/// (slot 0 for single-engine sessions; English and Hindi use slots 0 and 1 together).
/// Slot 0 has a stream attached at creation so no audio is lost while an engine is chosen.
final class CaptionAudioRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [Int: AsyncStream<AVAudioPCMBuffer>.Continuation] = [:]
    private var initialStream: AsyncStream<AVAudioPCMBuffer>?
    private var delivered: TimeInterval = 0
    private var isFinished = false

    init() {
        let pair = AsyncStream<AVAudioPCMBuffer>.makeStream(of: AVAudioPCMBuffer.self,
                                                            bufferingPolicy: .bufferingNewest(2000))
        continuations[0] = pair.continuation
        initialStream = pair.stream
    }

    var deliveredSeconds: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return delivered
    }

    /// Returns a stream of audio from now on (the first call for slot 0 returns everything since
    /// the start) and the recording time at which it begins. A previous stream of the same slot
    /// is finished; other slots keep receiving audio.
    func attach(slot: Int = 0) -> (stream: AsyncStream<AVAudioPCMBuffer>, startOffset: TimeInterval) {
        lock.lock()
        if slot == 0, let initial = initialStream {
            initialStream = nil
            lock.unlock()
            return (initial, 0)
        }
        let pair = AsyncStream<AVAudioPCMBuffer>.makeStream(of: AVAudioPCMBuffer.self,
                                                            bufferingPolicy: .bufferingNewest(2000))
        let previous = continuations[slot]
        let offset = delivered
        if isFinished {
            pair.continuation.finish()
            continuations[slot] = nil
        } else {
            continuations[slot] = pair.continuation
        }
        lock.unlock()
        previous?.finish()
        return (pair.stream, offset)
    }

    /// Ends one consumer's stream so audio no longer queues for it.
    func release(slot: Int) {
        lock.lock()
        let previous = continuations.removeValue(forKey: slot)
        if slot == 0 { initialStream = nil }
        lock.unlock()
        previous?.finish()
    }

    /// Stops delivering audio to engines but keeps counting time.
    func detach() {
        lock.lock()
        let previous = Array(continuations.values)
        continuations.removeAll()
        initialStream = nil
        lock.unlock()
        for continuation in previous { continuation.finish() }
    }

    func send(_ buffer: AVAudioPCMBuffer) {
        let rate = buffer.format.sampleRate
        let duration = rate > 0 ? Double(buffer.frameLength) / rate : 0
        lock.lock()
        delivered += duration
        let targets = Array(continuations.values)
        lock.unlock()
        for target in targets { target.yield(buffer) }
    }

    func finish() {
        lock.lock()
        isFinished = true
        let previous = Array(continuations.values)
        continuations.removeAll()
        lock.unlock()
        for continuation in previous { continuation.finish() }
    }
}

/// Where an engine reports its captions. `CaptionAssembler` is the normal sink; in
/// code-switching sessions each language gets its own sink that feeds `CaptionLanguageHub`.
protocol CaptionResultSink: AnyObject, Sendable {
    func setAutoCommit(_ policy: LiveCaptionStitcher.AutoCommitPolicy?)
    func updateOpen(_ words: [CaptionWord])
    /// Removes the one mutable phrase without changing the committed prefix.
    func clearOpen()
    func commit(_ words: [CaptionWord])
    func notice(_ message: String)
}

/// Keeps existing lightweight/test sinks source-compatible. Production sinks that display an
/// open phrase implement this explicitly.
extension CaptionResultSink {
    func clearOpen() {}
}

/// Thread-safe front for `LiveCaptionStitcher`. Every caption leaves through here so
/// engines that run one after another (or overlap during a restart) share one history.
final class CaptionAssembler: @unchecked Sendable {
    private let lock = NSLock()
    private var stitcher = LiveCaptionStitcher()
    private let sink: @Sendable (LiveTranscriptChunk) -> Void

    init(sink: @escaping @Sendable (LiveTranscriptChunk) -> Void) {
        self.sink = sink
    }

    func setAutoCommit(_ policy: LiveCaptionStitcher.AutoCommitPolicy?) {
        lock.lock()
        stitcher.autoCommit = policy
        lock.unlock()
    }

    /// A partial (volatile) hypothesis.
    func updateOpen(_ words: [CaptionWord]) {
        lock.lock()
        defer { lock.unlock() }
        for chunk in stitcher.updateOpen(words) {
            sink(chunk)
        }
    }

    /// Explicitly removes the mutable tail. An empty non-final chunk is a semantic clear signal
    /// to consumers; it is never persisted as transcript content.
    func clearOpen() {
        lock.lock()
        stitcher.clearOpen()
        lock.unlock()
        sink(LiveTranscriptChunk(text: "", isFinal: false, segments: []))
    }

    /// A final result.
    func commit(_ words: [CaptionWord]) {
        lock.lock()
        let chunk = stitcher.commit(words)
        lock.unlock()
        if let chunk {
            sink(chunk)
        }
        clearOpen()
    }

    /// A status message shown in place of the live caption. It is never final, so it is
    /// not saved as transcript.
    func notice(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        sink(LiveTranscriptChunk(text: message, isFinal: false, segments: []))
    }
}

extension CaptionAssembler: CaptionResultSink {}

/// Converts recorder buffers to the format a speech module asks for.
final class CaptionAudioConverter {
    private let outputFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?

    init(outputFormat: AVAudioFormat) {
        self.outputFormat = outputFormat
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let input = buffer.format
        if input.sampleRate == outputFormat.sampleRate,
           input.channelCount == outputFormat.channelCount,
           input.commonFormat == outputFormat.commonFormat,
           input.isInterleaved == outputFormat.isInterleaved {
            return buffer
        }
        if converter == nil || converterInputFormat != input {
            converter = AVAudioConverter(from: input, to: outputFormat)
            converterInputFormat = input
        }
        guard let converter, input.sampleRate > 0 else { return nil }
        let ratio = outputFormat.sampleRate / input.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return nil }
        var consumed = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        if status == .error || conversionError != nil || output.frameLength == 0 { return nil }
        return output
    }
}
