import Foundation
import SwiftData
import Observation
import OfflineEngineKit

extension MeetingDetailViewModel {
    public func exportPDF() throws -> Data {
        guard let meeting = meeting else { throw ExportError.emptyMeetingData }
        return try (exportService ?? ExportService(records: services.records)).generatePDFReport(for: meeting)
    }
    
    public func exportMarkdown() -> String {
        guard let meeting = meeting else { return "" }
        if let exportService = exportService {
            return exportService.generateMarkdown(for: meeting)
        }
        return "# \(meeting.title)\n\n\(generateCopyableSummaryText())"
    }
    
    public func exportPlainText() -> String {
        guard let meeting = meeting else { return "" }
        if let exportService = exportService {
            return exportService.generatePlainText(for: meeting)
        }
        return "MEETING MINUTES\nTITLE: \(meeting.title)\n\n\(generateCopyableSummaryText())"
    }
    
    public func canSubmitAIQuery(_ query: String) -> Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    
    public func submitAIQuery(_ query: String, completion: @escaping @MainActor (AIAnswerResponse) -> Void) {
        guard !isAnsweringQuestion, canSubmitAIQuery(query) else { return }
        isAnsweringQuestion = true
        questionTask = Task { @MainActor in
            defer { isAnsweringQuestion = false }
            do { completion(try await askAI(prompt: query)) }
            catch is CancellationError { }
            catch {
                let response = AIAnswerResponse(answer: error.localizedDescription, citations: [])
                aiChatHistory.append((prompt: query, response: response))
                completion(response)
            }
        }
    }

    public func cancelQuestion() {
        questionTask?.cancel()
    }

    public func askAI(prompt: String) async throws -> AIAnswerResponse {
        let turns = transcriptSegments.enumerated().map { index, segment in
            AnalysisTurn(id: "t\(index + 1)", text: segment.text, start: segment.startTime,
                         end: segment.endTime, speaker: segment.speaker?.name)
        }
        let points = try await questionAnswerer(prompt, turns)
        try Task.checkCancellation()
        var citations: [AICitation] = []
        var seen = Set<String>()
        for point in points {
            guard !point.evidence.isEmpty else { throw OfflineError.unavailable("The answer lacked transcript evidence. Please retry.") }
            for evidence in point.evidence {
                guard !evidence.quote.isEmpty, let turn = turns.first(where: {
                    (evidence.turnID == $0.id || evidence.turnID.hasPrefix($0.id + ".")) && $0.text.contains(evidence.quote)
                }) else { throw OfflineError.unavailable("The answer contained invalid transcript evidence. Please retry.") }
                if seen.insert(evidence.turnID + evidence.quote).inserted {
                    citations.append(AICitation(timestamp: turn.start, segmentText: evidence.quote))
                }
            }
        }
        let response = AIAnswerResponse(answer: points.isEmpty ? "Not discussed in this meeting." : points.map(\.text).joined(separator: "\n"), citations: citations)
        aiChatHistory.append((prompt: prompt, response: response))
        return response
    }

    public func seekToCitation(_ citation: AICitation) {
        seek(to: citation.timestamp)
        try? playbackService?.play()
    }
    
    public func clampZoomScale(_ scale: CGFloat) -> CGFloat {
        max(1.0, min(5.0, scale))
    }
    
    public func formatTimestamp(_ time: TimeInterval) -> String {
        Formatters.clock(time, padHours: true, alwaysShowHours: totalDuration >= 3600)
    }
    
    public func renderMarkdownSummary(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "")
    }
    
    public func generateEmailDraft() -> EmailDraft {
        let title = meeting?.title ?? "Meeting"
        let subject = "[\(Brand.appName) Minutes] \(title)"
        var body = "Hi Team,\n\nHere are the minutes from \(title):\n\n"
        if let content = minutesContent {
            body += Self.formattedMinutes(content) + "\n"
        }
        return EmailDraft(subject: subject, body: body)
    }
}
