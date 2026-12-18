import Foundation
import Speech
import AVFoundation
import CoreMedia

#if compiler(>=6.2)

/// Which iOS 26 transcriber to use for a locale.
@available(iOS 26.0, *)
struct ModernCaptionChoice: Sendable {
    /// The transcriber family: speech or dictation.
    enum Kind: Sendable {
        /// `SpeechTranscriber`: Apple's newest on-device model.
        case speech
        /// `DictationTranscriber`: the system dictation model. It covers more locales and older hardware.
        case dictation
    }

    let kind: Kind
    let locale: Locale
    let isInstalled: Bool
}

/// Finds which iOS 26 transcriber, if any, can caption a locale plan and whether its model is installed.
@available(iOS 26.0, *)
enum ModernCaptionResolver {
    /// First candidate locale that an iOS 26 transcriber supports, preferring `SpeechTranscriber`.
    /// Returns nil when neither supports any candidate, so the caller falls back to `SFSpeechRecognizer`.
    static func resolve(plan: LiveCaptionLocalePlan) async -> ModernCaptionChoice? {
        for identifier in plan.candidates {
            let requested = Locale(identifier: identifier)

            if SpeechTranscriber.isAvailable,
               let supported = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
                let module = SpeechTranscriber(locale: supported,
                                               transcriptionOptions: [],
                                               reportingOptions: [.volatileResults],
                                               attributeOptions: [])
                if let installed = await installState(of: module) {
                    return ModernCaptionChoice(kind: .speech, locale: supported, isInstalled: installed)
                }
            }

            if let supported = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
                let module = DictationTranscriber(locale: supported,
                                                  contentHints: [],
                                                  transcriptionOptions: [.punctuation],
                                                  reportingOptions: [.volatileResults, .frequentFinalization],
                                                  attributeOptions: [])
                if let installed = await installState(of: module) {
                    return ModernCaptionChoice(kind: .dictation, locale: supported, isInstalled: installed)
                }
            }
        }
        return nil
    }

    /// true = model installed, false = needs a download, nil = unsupported.
    private static func installState(of module: any SpeechModule) async -> Bool? {
        switch await AssetInventory.status(forModules: [module]) {
        case .installed: return true
        case .supported, .downloading: return false
        case .unsupported: return nil
        @unknown default: return nil
        }
    }
}

/// Live captions with iOS 26 `SpeechAnalyzer` and the chosen transcriber, sending results to the assembler.
@available(iOS 26.0, *)
final class SpeechAnalyzerCaptionEngine: @unchecked Sendable {
    private let choice: ModernCaptionChoice
    private let contextualStrings: [String]
    private let assembler: any CaptionResultSink
    /// Confidence given to results that carry none: 1 for single-engine captions, 0 ("unknown")
    /// when two languages are being compared.
    private let unknownConfidence: Float

    init(choice: ModernCaptionChoice, contextualStrings: [String], assembler: any CaptionResultSink,
         unknownConfidence: Float = 1.0) {
        self.choice = choice
        self.contextualStrings = contextualStrings
        self.assembler = assembler
        self.unknownConfidence = unknownConfidence
    }

    /// Downloads the on-device model if needed. Returns true when it is installed afterwards.
    /// Uses only Apple's asset service; no audio leaves the device.
    static func installAssets(for choice: ModernCaptionChoice) async -> Bool {
        let module: any SpeechModule
        switch choice.kind {
        case .speech:
            module = SpeechTranscriber(locale: choice.locale, transcriptionOptions: [],
                                       reportingOptions: [.volatileResults], attributeOptions: [])
        case .dictation:
            module = DictationTranscriber(locale: choice.locale, contentHints: [],
                                          transcriptionOptions: [.punctuation],
                                          reportingOptions: [.volatileResults, .frequentFinalization],
                                          attributeOptions: [])
        }
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                try await request.downloadAndInstall()
            }
        } catch {
            return false
        }
        return await AssetInventory.status(forModules: [module]) == .installed
    }

    /// Streams `audio` through a `SpeechAnalyzer` until it ends, then finalizes.
    func run(audio: AsyncStream<AVAudioPCMBuffer>, startOffset: TimeInterval) async throws {
        assembler.setAutoCommit(nil)
        let assembler = self.assembler
        let unknownConfidence = self.unknownConfidence

        let module: any SpeechModule
        let resultsTask: Task<Void, Error>
        switch choice.kind {
        case .speech:
            let transcriber = SpeechTranscriber(locale: choice.locale,
                                                transcriptionOptions: [],
                                                reportingOptions: [.volatileResults],
                                                attributeOptions: [.transcriptionConfidence])
            module = transcriber
            resultsTask = Task {
                for try await result in transcriber.results {
                    Self.deliver(text: result.text, range: result.range, isFinal: result.isFinal,
                                 offset: startOffset, unknownConfidence: unknownConfidence, assembler: assembler)
                }
            }
        case .dictation:
            let transcriber = DictationTranscriber(locale: choice.locale,
                                                   contentHints: [],
                                                   transcriptionOptions: [.punctuation],
                                                   reportingOptions: [.volatileResults, .frequentFinalization],
                                                   attributeOptions: [.transcriptionConfidence])
            module = transcriber
            resultsTask = Task {
                for try await result in transcriber.results {
                    Self.deliver(text: result.text, range: result.range, isFinal: result.isFinal,
                                 offset: startOffset, unknownConfidence: unknownConfidence, assembler: assembler)
                }
            }
        }

        // Keeps the model resident for the next recording. Failure is harmless.
        _ = try? await AssetInventory.reserve(locale: choice.locale)

        let analyzer = SpeechAnalyzer(modules: [module])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            resultsTask.cancel()
            throw SpeechTranscriptionError.recognizerUnavailable
        }
        if !contextualStrings.isEmpty {
            var context = AnalysisContext()
            context.contextualStrings[.general] = contextualStrings
            try? await analyzer.setContext(context)
        }

        let (inputSequence, inputBuilder) = AsyncStream<AnalyzerInput>.makeStream()
        do {
            try await analyzer.start(inputSequence: inputSequence)
        } catch {
            resultsTask.cancel()
            throw error
        }

        let converter = CaptionAudioConverter(outputFormat: format)
        for await buffer in audio {
            if Task.isCancelled { break }
            guard let converted = converter.convert(buffer) else { continue }
            inputBuilder.yield(AnalyzerInput(buffer: converted))
        }
        inputBuilder.finish()

        if Task.isCancelled {
            resultsTask.cancel()
            await analyzer.cancelAndFinishNow()
            return
        }
        do {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            try await resultsTask.value
        } catch {
            resultsTask.cancel()
            throw error
        }
    }

    private static func deliver(text: AttributedString, range: CMTimeRange, isFinal: Bool,
                                offset: TimeInterval, unknownConfidence: Float, assembler: any CaptionResultSink) {
        let plain = String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty else { return }
        let rawStart = range.start.seconds
        let rawEnd = range.end.seconds
        let start = (rawStart.isFinite ? rawStart : 0) + offset
        let end = (rawEnd.isFinite ? rawEnd : rawStart.isFinite ? rawStart : 0) + offset
        let confidence = Self.confidence(of: text) ?? unknownConfidence
        let words = CaptionWord.words(from: plain, start: start, end: max(start, end), confidence: confidence)
        if isFinal {
            assembler.commit(words)
        } else {
            assembler.updateOpen(words)
        }
    }

    /// Character-weighted mean of the per-run transcription confidence, nil when none is attached.
    private static func confidence(of text: AttributedString) -> Float? {
        var weighted = 0.0
        var weight = 0.0
        for run in text.runs {
            guard let value = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] else { continue }
            let length = Double(max(1, text[run.range].characters.count))
            weighted += Double(value) * length
            weight += length
        }
        guard weight > 0 else { return nil }
        return Float(min(1, max(0, weighted / weight)))
    }
}

#endif
