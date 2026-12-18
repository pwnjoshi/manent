import XCTest
import SwiftData
@testable import Manent

/// Signed versions of the formal minutes (Figma V1–V3) and the line diff used to compare them.
/// All text is invented test data.
@MainActor
final class MoMVersionTests: XCTestCase {
    func testDiffGroupsChangedLinesIntoOnePassage() {
        let old = "1. Attendance\nLena will own the checklist.\n2. Agenda"
        let new = "1. Attendance\nLena will own the checklist, with Omar as backup.\n2. Agenda"
        let hunks = TextLineDiff.hunks(from: old, to: new)
        XCTAssertEqual(hunks.count, 1)
        XCTAssertEqual(hunks.first?.removed, ["Lena will own the checklist."])
        XCTAssertEqual(hunks.first?.added, ["Lena will own the checklist, with Omar as backup."])
    }

    func testDiffOfIdenticalTextIsEmpty() {
        XCTAssertTrue(TextLineDiff.hunks(from: "a\nb", to: "a\n\nb").isEmpty)
    }

    func testEachSignatureKeepsAFrozenVersion() throws {
        let container = try ModelContainer(for: Meeting.self, TranscriptSegment.self, Speaker.self, Summary.self,
                                           ActionItem.self, Note.self, Tag.self, Folder.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let meeting = Meeting(title: "Garden club", status: .completed)
        container.mainContext.insert(meeting)
        let store = MoMSidecarStore(fileURL: nil)
        let png = Data([0x89, 0x50, 0x4E, 0x47])

        try MoMEditor.sign(meeting, signerName: "Lena Fox", place: nil, png: png, documentText: "Version one", store: store)
        XCTAssertEqual(store.sidecar(for: meeting.id).signedVersions.map(\.number), [1])
        XCTAssertEqual(store.sidecar(for: meeting.id).currentVersionNumber, 1)

        // Signing the same text again does not add a version.
        try MoMEditor.sign(meeting, signerName: "Lena Fox", place: nil, png: png, documentText: "Version one", store: store)
        XCTAssertEqual(store.sidecar(for: meeting.id).signedVersions.count, 1)

        // An amendment clears the signature; version 1 stays as it was signed.
        try MoMEditor.clearSignature(meeting, store: store)
        XCTAssertEqual(store.sidecar(for: meeting.id).currentVersionNumber, 2)
        try MoMEditor.sign(meeting, signerName: "Lena Fox", place: nil, png: png, documentText: "Version two", store: store)
        let versions = store.sidecar(for: meeting.id).signedVersions
        XCTAssertEqual(versions.map(\.number), [1, 2])
        XCTAssertEqual(versions.first?.text, "Version one")
    }
}
