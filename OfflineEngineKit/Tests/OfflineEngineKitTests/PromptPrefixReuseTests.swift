import XCTest
@testable import OfflineEngineKit

/// The model keeps the part of the previous prompt that the next prompt starts with, and reads only the rest.
final class PromptPrefixReuseTests: XCTestCase {
    private let instructions: [Int32] = Array(1...60)

    func testTheSharedInstructionsAreKeptAndTheRestIsReadAgain() {
        let first = instructions + [900, 901, 902]
        let second = instructions + [700, 701]
        XCTAssertEqual(LocalLanguageModel.reusablePrefixLength(cached: first, tokens: second, minimum: 48), 60)
    }

    func testAShortSharedStartClearsTheContext() {
        let first: [Int32] = Array(1...20) + [5, 5, 5]
        let second: [Int32] = Array(1...20) + [6, 6, 6]
        XCTAssertEqual(LocalLanguageModel.reusablePrefixLength(cached: first, tokens: second, minimum: 48), 0)
        XCTAssertEqual(LocalLanguageModel.reusablePrefixLength(cached: [], tokens: second, minimum: 48), 0)
    }

    func testTheSamePromptAgainStillReadsItsLastToken() {
        XCTAssertEqual(LocalLanguageModel.reusablePrefixLength(cached: instructions, tokens: instructions, minimum: 48), 59)
    }

    func testTheLedgerAddsUpCallsAndResets() {
        let ledger = ModelCallLedger()
        ledger.record(promptTokens: 400, reusedTokens: 0, outputTokens: 30, prefillMs: 900, decodeMs: 600)
        ledger.record(promptTokens: 420, reusedTokens: 380, outputTokens: 20, prefillMs: 100, decodeMs: 400)
        XCTAssertEqual(ledger.snapshot, ModelCallLedger.Totals(calls: 2, promptTokens: 820, reusedTokens: 380,
                                                               outputTokens: 50, prefillMs: 1000, decodeMs: 1000))
        var timings = AnalysisStageTimings()
        timings.addModelCalls(ledger.snapshot)
        XCTAssertTrue(timings.logDescription.contains("model_calls=2 prompt_tokens=820 reused_prompt_tokens=380"))
        ledger.reset()
        XCTAssertEqual(ledger.snapshot, ModelCallLedger.Totals())
    }
}
