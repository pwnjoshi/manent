import XCTest
@testable import Manent

/// "Try instead" suggestions under an answer Vidur could not find (Figma R8).
@MainActor
final class VidurTryInsteadTests: XCTestCase {
    func testKeyTermPrefersAProperNoun() {
        XCTAssertEqual(VidurTryInstead.keyTerm(in: "What did we decide about the Lisbon office?"), "Lisbon")
    }

    func testKeyTermFallsBackToTheLongestWord() {
        XCTAssertEqual(VidurTryInstead.keyTerm(in: "what about the warehouse lease"), "warehouse")
    }

    func testSuggestionsIncludeSeriesWhenThereIsOne() {
        let suggestions = VidurTryInstead.make(for: "Who owns the Lisbon office?", seriesName: "Garden club")
        XCTAssertEqual(suggestions.map(\.action), [.search("Lisbon"), .ask("What did the Garden club series decide?")])
    }
}
