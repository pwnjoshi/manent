import XCTest
import Foundation
import SwiftData
@testable import Manent

@MainActor
final class ExportAndAIE2ETests: XCTestCase {
    func testLocalSummaryCanBeExportedAsPDFAndMarkdown() async throws {
        let meeting = Meeting(title: "Release review", status: .completed)
        meeting.summary = Summary(executiveSummary: "The release was approved.",
                                  keyPoints: ["Alice will run the device test tomorrow."],
                                  keyDecisions: ["Approve the release."])
        let export = ExportService()
        let pdf = try export.generatePDFReport(for: meeting)
        XCTAssertTrue(pdf.starts(with: Data("%PDF".utf8)))
        XCTAssertGreaterThan(pdf.count, 100)
        let detail = MeetingDetailViewModel(meeting: meeting, exportService: export)
        XCTAssertTrue(detail.exportMarkdown().contains("Release review"))
    }
}
