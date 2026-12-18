import Foundation

/// Errors thrown by the export service
public enum ExportError: LocalizedError, Sendable, Equatable {
    case pdfGenerationFailed(String)
    case emptyMeetingData
    case fileWriteFailed(String)
    
    public var errorDescription: String? {
        switch self {
        case .pdfGenerationFailed(let reason):
            return String(localized: "Failed to render PDF report: \(reason)")
        case .emptyMeetingData:
            return String(localized: "Meeting does not contain sufficient data to export.")
        case .fileWriteFailed(let reason):
            return String(localized: "Failed to write exported file: \(reason)")
        }
    }
}

/// Protocol defining export capabilities for meeting minutes. Main-actor bound: meetings are SwiftData models
/// read on the main actor, and the record store the exporter reads is main-actor isolated.
@MainActor
public protocol ExportServiceProtocol: AnyObject, Sendable {
    /// Generates a multi-page PDF report containing branded headers, summary, action items, and transcript
    func generatePDFReport(for meeting: Meeting) throws -> Data
    
    /// Generates CommonMark formatted Markdown text for export or note apps
    func generateMarkdown(for meeting: Meeting) -> String
    
    /// Generates clean plain text suitable for email sharing or clipboard copying
    func generatePlainText(for meeting: Meeting) -> String
}
