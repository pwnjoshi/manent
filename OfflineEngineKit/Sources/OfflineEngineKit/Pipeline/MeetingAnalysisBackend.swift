import Foundation

/// Keeps orchestration testable without downloading models or replacing the
/// actual production inference path with a heuristic fallback.
protocol MeetingAnalysisSession {
    var inputTokenLimit: Int { get }
    /// Where this session runs. The pipeline reloads a GPU session on the CPU when the
    /// app moves to the background, and back on the GPU when it returns.
    var placement: ComputePlacement { get }
    /// The overview pass: up to three of `facts` with a copy edit of each, in reading order. nil means no answer.
    func draftOverviewContext(_ facts: [SupportedPoint], transcript: [AnalysisTurn],
                              outcomes: [SupportedPoint]) throws -> [(index: Int, text: String)]?
    func reviewCaptionContext(_ contexts: [[String: String]]) throws -> [Int]?
    /// The summary pass: two to four sentences written from the checked facts only. nil means no answer, and the
    /// deterministic overview stays.
    func writeSummary(_ facts: SummaryFacts) throws -> String?
    /// The discussion pass for one window of "L<n> [speaker] text" lines: each point with the 1-based line numbers it
    /// cites. nil means no answer for this window.
    func writeDiscussion(_ lines: [String]) throws -> [(text: String, lines: [Int])]?
    /// English text for Hindi or Hinglish turns, keyed by turn ID. Only IDs that were given are returned. Nil means
    /// this session cannot translate; the minutes model then reads the original text.
    func translateToEnglish(_ turns: [AnalysisTurn]) throws -> [String: String]?
    func inputTokenCount(turns: [AnalysisTurn], meetingDate: Date, timezone: String, question: String?) throws -> Int
    func analyze(turns: [AnalysisTurn], meetingDate: Date, timezone: String, question: String?) throws -> LocalAnalysisResult
    /// Participant names and the agenda are untrusted prompt context. Conformers that
    /// ignore them inherit the default, which forwards to the context-free methods.
    func inputTokenCount(turns: [AnalysisTurn], meetingDate: Date, timezone: String, question: String?,
                         participants: [String], agenda: String?) throws -> Int
    func analyze(turns: [AnalysisTurn], meetingDate: Date, timezone: String, question: String?,
                 participants: [String], agenda: String?) throws -> LocalAnalysisResult
    /// Task step 1: for every line, in order, whether it asks, assigns or promises future work.
    /// nil means the session cannot answer and the step is skipped.
    func markTaskLines(_ lines: [String]) throws -> [Bool]?
    /// Task step 2: what the marked line does, a short title, and its owner chosen only from `names`.
    /// nil means no usable answer for this line.
    func reviewTaskLine(before: [String], line: String, after: [String], names: [String]) throws -> TaskLineReview?
}

extension MeetingAnalysisSession {
    func draftOverviewContext(_ facts: [SupportedPoint], transcript: [AnalysisTurn],
                              outcomes: [SupportedPoint]) throws -> [(index: Int, text: String)]? { nil }
    func reviewCaptionContext(_ contexts: [[String: String]]) throws -> [Int]? { nil }
    func writeSummary(_ facts: SummaryFacts) throws -> String? { nil }
    func writeDiscussion(_ lines: [String]) throws -> [(text: String, lines: [Int])]? { nil }
    func translateToEnglish(_ turns: [AnalysisTurn]) throws -> [String: String]? { nil }
    func markTaskLines(_ lines: [String]) throws -> [Bool]? { nil }
    func reviewTaskLine(before: [String], line: String, after: [String], names: [String]) throws -> TaskLineReview? { nil }

    var placement: ComputePlacement { .independent }

    func inputTokenCount(turns: [AnalysisTurn], meetingDate: Date, timezone: String, question: String?,
                         participants: [String], agenda: String?) throws -> Int {
        try inputTokenCount(turns: turns, meetingDate: meetingDate, timezone: timezone, question: question)
    }

    func analyze(turns: [AnalysisTurn], meetingDate: Date, timezone: String, question: String?,
                 participants: [String], agenda: String?) throws -> LocalAnalysisResult {
        try analyze(turns: turns, meetingDate: meetingDate, timezone: timezone, question: question)
    }
}

extension LocalLanguageModel: MeetingAnalysisSession {}

protocol MeetingAnalysisBackend: Sendable {
    func verifiedFolder(_ profile: ModelProfile) async throws -> URL
    func transcribe(audio: URL, folder: URL, languageCode: String?) async throws -> [AnalysisTurn]
    func diarize(audio: URL, folder: URL) async throws -> [SpeakerSpan]
    /// Vocabulary priming and per-meeting language memory. Conformers that ignore them inherit the default.
    func transcribe(audio: URL, folder: URL, request: SpeechRequest) async throws -> [AnalysisTurn]
    /// A named-attendee voice count. Conformers that ignore it inherit the default.
    func diarize(audio: URL, folder: URL, expectedSpeakers: Int?) async throws -> [SpeakerSpan]
    /// Diarization plus one voice embedding per label. Conformers without embeddings inherit a default
    /// that returns none, so voices simply stay unnamed.
    func diarizeWithEmbeddings(audio: URL, folder: URL, expectedSpeakers: Int?) async throws -> SpeakerDiarizationOutput
    /// One voice embedding for an enrolment recording. Conformers without the model inherit nil.
    func embedVoiceSample(audio: URL, folder: URL) async throws -> [Float]?
    func makeSession(folder: URL, configuration: LocalModelConfiguration) throws -> any MeetingAnalysisSession
    func isInstalled(_ profile: ModelProfile) async -> Bool
    /// Frees a speech engine kept loaded between transcription calls, before another
    /// large model loads. Conformers without a cache inherit the no-op.
    func releaseSpeechEngine() async
}

extension MeetingAnalysisBackend {
    func isInstalled(_ profile: ModelProfile) async -> Bool { true }
    func releaseSpeechEngine() async {}
    func transcribe(audio: URL, folder: URL, request: SpeechRequest) async throws -> [AnalysisTurn] {
        try await transcribe(audio: audio, folder: folder, languageCode: request.languageCode)
    }
    func diarize(audio: URL, folder: URL, expectedSpeakers: Int?) async throws -> [SpeakerSpan] {
        try await diarize(audio: audio, folder: folder)
    }
    func diarizeWithEmbeddings(audio: URL, folder: URL, expectedSpeakers: Int?) async throws -> SpeakerDiarizationOutput {
        SpeakerDiarizationOutput(spans: try await diarize(audio: audio, folder: folder, expectedSpeakers: expectedSpeakers))
    }
    func embedVoiceSample(audio: URL, folder: URL) async throws -> [Float]? { nil }
}

struct LocalMeetingAnalysisBackend: MeetingAnalysisBackend {
    func isInstalled(_ profile: ModelProfile) async -> Bool {
        await OfflineModelStore.shared.isInstalled(profile)
    }
    func verifiedFolder(_ profile: ModelProfile) async throws -> URL {
        try await OfflineModelStore.shared.verifiedFolder(profile)
    }
    func transcribe(audio: URL, folder: URL, languageCode: String?) async throws -> [AnalysisTurn] {
        try await LocalSpeech.transcribe(audio: audio, folder: folder, languageCode: languageCode)
    }
    func diarize(audio: URL, folder: URL) async throws -> [SpeakerSpan] {
        try await LocalSpeech.diarize(audio: audio, folder: folder)
    }
    func transcribe(audio: URL, folder: URL, request: SpeechRequest) async throws -> [AnalysisTurn] {
        try await LocalSpeech.transcribe(audio: audio, folder: folder, languageCode: request.languageCode,
                                         vocabulary: request.vocabulary, memory: request.memory)
    }
    func diarize(audio: URL, folder: URL, expectedSpeakers: Int?) async throws -> [SpeakerSpan] {
        try await LocalSpeech.diarize(audio: audio, folder: folder, expectedSpeakers: expectedSpeakers)
    }
    func diarizeWithEmbeddings(audio: URL, folder: URL, expectedSpeakers: Int?) async throws -> SpeakerDiarizationOutput {
        try await LocalSpeech.diarizeWithEmbeddings(audio: audio, folder: folder, expectedSpeakers: expectedSpeakers)
    }
    func embedVoiceSample(audio: URL, folder: URL) async throws -> [Float]? {
        try await LocalSpeech.embedVoiceSample(audio: audio, folder: folder)
    }
    func makeSession(folder: URL, configuration: LocalModelConfiguration) throws -> any MeetingAnalysisSession {
        try LocalLanguageModel(url: folder.appendingPathComponent("model.gguf"), configuration: configuration)
    }
    func releaseSpeechEngine() async {
        await LocalSpeech.releaseCachedEngine()
    }
}
