import Foundation

extension MeetingAnalysisPipeline {
    // MARK: - Task finding

    /// Runs the two task steps over the whole meeting. Step 1 marks candidate lines; step 2 classifies each marked
    /// line with its context, titles it and picks the owner, and only assignments and promises are kept. Returns nil
    /// when the session answers no step-1 call, so the reducer keeps its earlier task sources. A failed call for one
    /// window or one line is skipped, never fatal.
    ///
    /// It runs on the caller's actor (`isolation`), so the pipeline's model session never leaves the pipeline.
    static func findTasks(in turns: [AnalysisTurn], session: any MeetingAnalysisSession,
                          participants: [String], cooling: TaskStepCooling = TaskStepCooling(),
                          isolation: isolated (any Actor)? = #isolation) async throws -> [TaskFinding]? {
        let speakerNames = SpeakerNameInference.infer(turns: turns, participants: participants, speakerNames: [:])
        let lines = TaskFindingPlanner.lines(turns)
        var counts = TaskStepCounts()
        counts.lines = lines.count
        defer { TaskStepDiagnostics.record(counts) }
        guard !lines.isEmpty else { return [] }
        var answered = false
        var marked: [Int] = []
        /// One model call that waits out heat: it waits for the phone to cool first, and when the call fails because
        /// the phone got too warm during it, it waits again and tries once more. `failed` reports any other failure.
        func modelCall<T>(_ body: () throws -> T?) async throws -> (value: T?, failed: Bool) {
            for attempt in 0..<2 {
                let waited = try await cooling.waitUntilCool()
                if waited > 0 { counts.coolingWaitMs = (counts.coolingWaitMs ?? 0) + waited }
                do {
                    return (try body(), false)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try Task.checkCancellation()
                    if attempt == 0, cooling.isTooWarm() { continue }
                    return (nil, true)
                }
            }
            return (nil, true)
        }
        /// Marks one window; a window that fails whole (too long for the model, or an answer cut short) is
        /// retried once as two halves, so one bad window cannot hide every task in it.
        func mark(_ window: Range<Int>, splitOnFailure: Bool) async throws {
            try Task.checkCancellation()
            counts.windows += 1
            let prompts = lines[window].map { TaskFindingPlanner.promptText($0, speakerNames: speakerNames) }
            var indices: [Int]?
            if let marks = try await modelCall({ try session.markTaskLines(prompts) }).value {
                indices = TaskFindingPlanner.markedIndices(marks, window: window)
            }
            if let indices {
                counts.windowsAnswered += 1
                answered = true
                marked += indices
            } else if splitOnFailure, window.count > 1 {
                let middle = window.lowerBound + window.count / 2
                try await mark(window.lowerBound..<middle, splitOnFailure: false)
                try await mark(middle..<window.upperBound, splitOnFailure: false)
            } else {
                counts.linesUnanswered += window.count
            }
        }
        for window in TaskFindingPlanner.windows(lines, speakerNames: speakerNames) {
            try await mark(window, splitOnFailure: true)
        }
        counts.marked = marked.count
        guard answered else { return nil }
        let names = TaskFindingPlanner.candidateNames(turns: turns, participants: participants, speakerNames: speakerNames)
        var findings: [TaskFinding] = []
        for index in marked.prefix(TaskFindingPlanner.maxFindings) {
            try Task.checkCancellation()
            let context = TaskFindingPlanner.ownerContext(lines, index: index, speakerNames: speakerNames)
            counts.reviews += 1
            let outcome = try await modelCall {
                try session.reviewTaskLine(before: context.before, line: context.line, after: context.after, names: names)
            }
            guard !outcome.failed, let review = outcome.value else { counts.reviewFailures += 1; continue }
            counts.kinds[review.kind.rawValue, default: 0] += 1
            guard review.kind.isTask else { continue }
            let title = review.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let line = lines[index]
            findings.append(TaskFinding(turnID: line.turnID, sentence: line.sentence, title: title,
                                        owner: TaskFindingPlanner.verifiedOwner(review.owner, names: names)))
        }
        counts.findings = findings.count
        return findings
    }

    /// Use the actual model tokenizer, including instructions and question, to
    /// fit inputs without discarding any transcript text. Plans are checkpointed
    /// so a resumed run cannot skip different chunks after finer splitting.
    static func fittedAnalysisChunks(_ turns: [AnalysisTurn], model: any MeetingAnalysisSession,
        meetingDate: Date, timezone: String, question: String? = nil, maxJSONBytes: Int = 1200,
        participants: [String] = [], agenda: String? = nil) throws -> [[AnalysisTurn]] {
        var fitted: [[AnalysisTurn]] = [], seen = Set<[String]>()
        func fit(_ chunk: [AnalysisTurn]) throws {
            try Task.checkCancellation()
            guard !chunk.isEmpty else { return }
            if try model.inputTokenCount(turns: chunk, meetingDate: meetingDate, timezone: timezone, question: question,
                                         participants: participants, agenda: agenda) <= model.inputTokenLimit {
                if seen.insert(chunk.map(\.id)).inserted { fitted.append(chunk) }
            } else if chunk.count > 1 {
                let middle = chunk.count / 2
                try fit(Array(chunk[..<middle]))
                try fit(Array(chunk[middle...]))
            } else {
                let turn = chunk[0], characters = Array(chunk[0].text)
                guard characters.count > 1 else {
                    throw OfflineError.unavailable("The model context cannot fit this input. Shorten the question or restart analysis.")
                }
                let middle = characters.count / 2
                try fit([AnalysisTurn(id: turn.id + ".0", text: String(characters[..<middle]), start: turn.start, end: turn.end, speaker: turn.speaker)])
                try fit([AnalysisTurn(id: turn.id + ".1", text: String(characters[middle...]), start: turn.start, end: turn.end, speaker: turn.speaker)])
            }
        }
        for chunk in analysisChunks(turns, maxJSONBytes: maxJSONBytes) { try fit(chunk) }
        return fitted
    }

    // MARK: - Transcript chunks

    // Never equate a diarized voice label with a named attendee. Ambiguous or
    // overlapping speech remains unassigned rather than guessing an owner.
    static func assignSpeakers(turns: [AnalysisTurn], spans: [SpeakerSpan]) -> [AnalysisTurn] {
        turns.map { turn in
            var overlap: [String: Double] = [:]
            for span in spans {
                overlap[span.speaker, default: 0] += max(0, min(turn.end, span.end) - max(turn.start, span.start))
            }
            let ranked = overlap.sorted { $0.value > $1.value }
            let duration = max(0, turn.end - turn.start)
            let winner = ranked.first
            let label = duration > 0 && (winner?.value ?? 0) >= duration * 0.6
                && (ranked.dropFirst().first?.value ?? 0) < duration * 0.2 ? winner?.key : nil
            return AnalysisTurn(id: turn.id, text: turn.text, start: turn.start, end: turn.end, speaker: label)
        }
    }

    /// Bounded Unicode-safe fragments keep even a long uninterrupted speaker
    /// turn within the model's input budget. Evidence IDs survive checkpointing.
    static func splitTurns(_ turns: [AnalysisTurn]) -> [AnalysisTurn] {
        var fragments: [AnalysisTurn] = []
        for turn in turns {
            guard !turn.text.isEmpty else { continue }
            if turn.text.utf8.count <= 600 { fragments.append(turn); continue }
            var parts: [String] = [], part = "", bytes = 0
            for character in turn.text {
                let next = String(character)
                if bytes + next.utf8.count > 600 && !part.isEmpty {
                    parts.append(part); part = ""; bytes = 0
                }
                part += next; bytes += next.utf8.count
            }
            if !part.isEmpty { parts.append(part) }
            for (index, text) in parts.enumerated() {
                fragments.append(AnalysisTurn(id: "\(turn.id).\(index)", text: text,
                    start: turn.start, end: turn.end, speaker: turn.speaker))
            }
        }
        return fragments
    }

    static func analysisChunks(_ turns: [AnalysisTurn], maxJSONBytes: Int = 1800) -> [[AnalysisTurn]] {
        let fragments = splitTurns(turns)
        let encoder = JSONEncoder()
        func inputBytes(_ values: [AnalysisTurn]) -> Int {
            // Speaker labels are unknown while recording and present afterwards.
            // Budgeting with a fixed label keeps the plan identical in both cases,
            // so chunks analyzed during recording can be reused.
            let budgeted = values.map {
                AnalysisTurn(id: $0.id, text: $0.text, start: $0.start, end: $0.end, speaker: "Speaker 1")
            }
            return (try? encoder.encode(budgeted).count) ?? Int.max
        }
        var result: [[AnalysisTurn]] = [], chunk: [AnalysisTurn] = []
        for turn in fragments {
            if inputBytes(chunk + [turn]) > maxJSONBytes && !chunk.isEmpty {
                result.append(chunk)
                chunk = Array(chunk.suffix(1))
                if inputBytes(chunk + [turn]) > maxJSONBytes { chunk = [] }
            }
            chunk.append(turn)
        }
        if !chunk.isEmpty { result.append(chunk) }
        return result
    }
}
