import Foundation

/// Totals for every language-model call since the last reset, so the stage log can tell prompt reading from answer
/// writing and show how much of each prompt was kept from the call before.
final class ModelCallLedger: @unchecked Sendable {
    static let shared = ModelCallLedger()

    struct Totals: Equatable {
        var calls = 0
        var promptTokens = 0
        var reusedTokens = 0
        var outputTokens = 0
        var prefillMs = 0
        var decodeMs = 0
    }

    private let lock = NSLock()
    private var totals = Totals()

    func reset() {
        lock.lock(); defer { lock.unlock() }
        totals = Totals()
    }

    func record(promptTokens: Int, reusedTokens: Int, outputTokens: Int, prefillMs: Int, decodeMs: Int) {
        lock.lock(); defer { lock.unlock() }
        totals.calls += 1
        totals.promptTokens += promptTokens
        totals.reusedTokens += reusedTokens
        totals.outputTokens += outputTokens
        totals.prefillMs += prefillMs
        totals.decodeMs += decodeMs
    }

    var snapshot: Totals {
        lock.lock(); defer { lock.unlock() }
        return totals
    }
}

extension AnalysisStageTimings {
    mutating func addModelCalls(_ totals: ModelCallLedger.Totals) {
        modelCalls = totals.calls
        promptTokens = totals.promptTokens
        reusedPromptTokens = totals.reusedTokens
        outputTokens = totals.outputTokens
        prefillMs = totals.prefillMs
        decodeMs = totals.decodeMs
    }
}
