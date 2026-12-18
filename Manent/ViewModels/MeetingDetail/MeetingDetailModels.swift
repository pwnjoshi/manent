import Foundation
import SwiftData
import Observation
import OfflineEngineKit

/// Segmented tabs available on the meeting detail screen
public enum MeetingDetailTab: String, CaseIterable, Sendable {
    case summary = "summary"
    case transcript = "transcript"
    case actionItems = "actionItems"
    case notesMedia = "notesMedia"
    
    public var title: String {
        switch self {
        case .summary: return "Summary"
        case .transcript: return "Transcript"
        case .actionItems: return "Action Items"
        case .notesMedia: return "Notes & Media"
        }
    }
}

/// Toolbar actions menu options on the meeting detail screen
public enum MeetingDetailAction: String, CaseIterable, Sendable {
    case exportMinutes = "exportMinutes"
    case share = "share"
    case rename = "rename"
    case delete = "delete"
}

/// Formats available for minutes export
public enum ExportFormat: String, Sendable {
    case pdf = "pdf"
    case markdownText = "markdownText"
    case plainText = "plainText"
}

/// Grounded AI citation with precise timestamp
public struct AICitation: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: TimeInterval
    public let formattedTimecode: String
    public let snippet: String
    
    public init(id: UUID = UUID(), timestamp: TimeInterval, formattedTimecode: String, snippet: String = "") {
        self.id = id
        self.timestamp = timestamp
        self.formattedTimecode = formattedTimecode
        self.snippet = snippet
    }
    
    public init(id: UUID = UUID(), timestamp: TimeInterval, segmentText: String = "", formattedTimecode: String? = nil, snippet: String = "") {
        self.id = id
        self.timestamp = timestamp
        self.snippet = snippet.isEmpty ? segmentText : snippet
        self.formattedTimecode = formattedTimecode ?? Formatters.timecode(timestamp)
    }
}

/// Structured Ask AI answer with timecode citations
public struct AIAnswerResponse: Sendable, Equatable {
    public let answer: String
    public var text: String { answer }
    public let citations: [AICitation]
    
    public init(answer: String, citations: [AICitation] = []) {
        self.answer = answer
        self.citations = citations
    }
    
    public init(text: String, citations: [AICitation] = []) {
        self.answer = text
        self.citations = citations
    }
}

/// Email draft output for executive distribution
public struct EmailDraft: Sendable, Equatable {
    public let subject: String
    public let body: String
    
    public init(subject: String, body: String) {
        self.subject = subject
        self.body = body
    }
}
