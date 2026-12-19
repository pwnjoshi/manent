import XCTest
@testable import Manent

/// The shared sidecar writer creates its folder, keeps the encoder's options, and never replaces a good file
/// with a value that could not be encoded.
final class ProtectedJSONFileTests: XCTestCase {
    private struct Entry: Codable, Equatable {
        let name: String
        let due: Date
    }

    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        root = nil
        try super.tearDownWithError()
    }

    func testWritesIntoAFolderThatDoesNotExistYetAndReadsBack() throws {
        let url = root.appendingPathComponent("nested/sidecar/entries.json")
        let entries = ["b": Entry(name: "Repaint the shed", due: Date(timeIntervalSince1970: 1_800_000_000)),
                       "a": Entry(name: "Order compost", due: Date(timeIntervalSince1970: 1_800_086_400))]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        try ProtectedJSONFile.write(entries, to: url, encoder: encoder)

        let data = try Data(contentsOf: url)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertLessThan(try XCTUnwrap(text.range(of: "\"a\"")).lowerBound,
                          try XCTUnwrap(text.range(of: "\"b\"")).lowerBound, "the caller's encoder options are kept")
        XCTAssertTrue(text.contains("2027-01-15T08:00:00Z"), "dates use the caller's strategy")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode([String: Entry].self, from: data), entries)
    }

    func testAReplacementOverwritesTheWholeFile() throws {
        let url = root.appendingPathComponent("names.json")
        try ProtectedJSONFile.write(["Tool library", "Seed swap", "Bike repair"], to: url)
        try ProtectedJSONFile.write(["Seed swap"], to: url)
        XCTAssertEqual(try JSONDecoder().decode([String].self, from: Data(contentsOf: url)), ["Seed swap"])
    }

    func testAValueThatCannotBeEncodedLeavesTheSavedFileAsItWas() throws {
        let url = root.appendingPathComponent("readings.json")
        try ProtectedJSONFile.write([1.5, 2.5], to: url)
        let saved = try Data(contentsOf: url)

        // The default encoder refuses non-finite numbers, so nothing may be written.
        XCTAssertThrowsError(try ProtectedJSONFile.write([Double.nan], to: url))

        XCTAssertEqual(try Data(contentsOf: url), saved)
    }

    /// Meeting side files stay out of backups after every write, because an atomic write replaces the file.
    func testMeetingFilesStayExcludedFromBackupAcrossRewrites() throws {
        let meetingFile = root.appendingPathComponent("records/meeting-notes.json")
        let userFile = root.appendingPathComponent("records/library.json")

        try ProtectedJSONFile.write(["first": "Water the seedlings"], to: meetingFile, excludedFromBackup: true)
        try ProtectedJSONFile.write(["second": "Label the trays"], to: meetingFile, excludedFromBackup: true)
        try ProtectedJSONFile.write(["template": "Garden club"], to: userFile)

        let meetingValues = try meetingFile.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(meetingValues.isExcludedFromBackup, true)
        let userValues = try userFile.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(userValues.isExcludedFromBackup, false)
    }
}
