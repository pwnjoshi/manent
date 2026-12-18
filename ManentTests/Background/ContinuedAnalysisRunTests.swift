import XCTest
@testable import Manent

/// Registering an identifier that Info.plist does not permit raises an exception in
/// BackgroundTasks, so the identifier must be chosen from the permitted patterns.
final class ContinuedAnalysisRunTests: XCTestCase {
    private let permitted = [
        "com.manent.app.offline-analysis",
        "com.manent.app.continued-analysis.*",
        "com.manent.app.JK2M3K5ACG.continued-analysis.*",
    ]

    func testPrefersTheRunningBundleIdentifierWhenPermitted() {
        let identifier = ContinuedAnalysisRun.continuedTaskIdentifier(
            bundleIdentifier: "com.manent.app.JK2M3K5ACG", permitted: permitted, suffix: "abc")
        XCTAssertEqual(identifier, "com.manent.app.JK2M3K5ACG.continued-analysis.abc")
    }

    func testFallsBackToTheProjectPrefixForAnUnlistedBundleIdentifier() {
        let identifier = ContinuedAnalysisRun.continuedTaskIdentifier(
            bundleIdentifier: "com.example.resigned", permitted: permitted, suffix: "abc")
        XCTAssertEqual(identifier, "com.manent.app.continued-analysis.abc")
    }

    func testReturnsNilWhenNoPatternPermitsContinuedTasks() {
        let identifier = ContinuedAnalysisRun.continuedTaskIdentifier(
            bundleIdentifier: "com.manent.app", permitted: ["com.manent.app.offline-analysis"], suffix: "abc")
        XCTAssertNil(identifier)
    }

    func testShippedInfoPlistPermitsContinuedTasks() throws {
        let bundle = Bundle(for: ContinuedAnalysisRun.self)
        let identifiers = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])
        XCTAssertNotNil(ContinuedAnalysisRun.continuedTaskIdentifier(
            bundleIdentifier: "com.manent.app", permitted: identifiers, suffix: "abc"))
    }
}
