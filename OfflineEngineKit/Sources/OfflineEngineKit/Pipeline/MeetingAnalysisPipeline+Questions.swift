import Foundation

extension MeetingAnalysisPipeline {
    // MARK: - Questions about a transcript

    /// Answers a short question from the transcript with the minutes model, reading only the transcript windows that
    /// share the most words with the question. Each returned point carries its transcript evidence.
    public func answer(question: String, turns: [AnalysisTurn], model: VidurModel = .fast) async throws -> [SupportedPoint] {
        guard !running else { throw OfflineError.unavailable("Wait for the current analysis to finish or pause it first.") }
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              question.utf8.count <= 300, !turns.isEmpty else {
            throw OfflineError.unavailable("Ask a short question after a transcript is available.")
        }
        running = true
        defer { running = false }
        // Like a full run: let recording-time work finish and the assistant's warm model unload first.
        try await waitForRecordingWork()
        OfflineProcessingGate.begin()
        defer { OfflineProcessingGate.end() }
        try checkConditions()
        guard let profile = try OfflineModelStore.profiles().first(where: { $0.id == model.rawValue }) else {
            throw OfflineError.unavailable("The offline analysis model is unavailable.")
        }
        let folder = try await backend.verifiedFolder(profile)
        await backend.releaseSpeechEngine()
        let model = try backend.makeSession(folder: folder, configuration: Self.modelConfiguration)
        let referenceDate = Date(), timezone = TimeZone.current.identifier
        var points: [SupportedPoint] = []
        var seen = Set<String>()
        let chunks = try Self.fittedAnalysisChunks(turns, model: model, meetingDate: referenceDate,
            timezone: timezone, question: question, maxJSONBytes: 900)
        // Chat should feel immediate. Rank bounded transcript windows by the
        // question vocabulary instead of decoding every historical chunk. The
        // answer remains transcript-grounded; callers can ask a follow-up when
        // no ranked passage supports it.
        let budget = profile.id == VidurModel.fast.rawValue ? 2 : 3
        for chunk in Self.rankedQuestionChunks(chunks, question: question, limit: budget) {
            try checkConditions()
            let result = try model.analyze(turns: chunk, meetingDate: referenceDate, timezone: timezone, question: question)
            for point in result.discussion where seen.insert(point.text.lowercased()).inserted { points.append(point) }
        }
        return points
    }

    private static func rankedQuestionChunks(_ chunks: [[AnalysisTurn]], question: String, limit: Int) -> [[AnalysisTurn]] {
        let terms = Set(question.lowercased().split { !$0.isLetter && !$0.isNumber }
            .map(String.init).filter { $0.count > 2 })
        guard !terms.isEmpty else { return Array(chunks.prefix(limit)) }
        return chunks.enumerated().sorted { lhs, rhs in
            func score(_ chunk: [AnalysisTurn]) -> Int {
                let text = chunk.map(\.text).joined(separator: " ").lowercased()
                return terms.reduce(into: 0) { total, term in if text.contains(term) { total += 1 } }
            }
            let left = score(lhs.element), right = score(rhs.element)
            return left == right ? lhs.offset < rhs.offset : left > right
        }.prefix(limit).map(\.element)
    }
}
