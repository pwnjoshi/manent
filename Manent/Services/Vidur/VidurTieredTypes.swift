import Foundation
import OfflineEngineKit

/// How settled a streamed answer update is: instant, being refined, or final.
public enum VidurAnswerStage: Sendable, Equatable {
    /// A usable answer that may still be replaced.
    case instant
    /// The deep answer is being written. `answer` holds the quick answer or the words written so far.
    case refining
    case final
}

/// Which tier produced an answer.
public enum VidurAnswerTier: Sendable, Equatable {
    case none
    /// Tier 0: read from the saved minutes, tasks, decisions, people and agenda.
    case structured
    /// Tier 1: transcript matches ranked by BM25, written as a short sentence. The exact words are the sources.
    case quote
    /// Tier 2: written by an on-device model from the retrieved minutes and transcript passages.
    case generated
}

/// One update streamed by `VidurTieredAnswerService`: its stage, tier and the answer so far.
public struct VidurAnswerUpdate: Sendable, Equatable {
    public let stage: VidurAnswerStage
    public let tier: VidurAnswerTier
    public let answer: VidurAnswer?
}

/// Meetings Vidur may search when the meeting it was opened from cannot answer: its series first, then the rest.
public struct VidurWiderScope: Sendable {
    /// Which wider set this is: the meeting's series or all meetings.
    public enum Kind: Sendable, Equatable { case series, allMeetings }

    public let kind: Kind
    public let sources: [VidurSourceMeeting]
    public let facts: [VidurMeetingFacts]

    public init(kind: Kind, sources: [VidurSourceMeeting], facts: [VidurMeetingFacts]) {
        self.kind = kind
        self.sources = sources
        self.facts = facts
    }
}

extension VidurAnswer {
    /// The same answer with a one-line scope note in front ("This meeting hasn't happened yet, ...").
    func withScopeNote(_ note: String) -> VidurAnswer {
        VidurAnswer(text: VidurScopeNote.prefixed(text, note: note), citations: citations, kind: kind, notice: notice,
                    people: people, relatedTasks: relatedTasks, suggestions: suggestions)
    }
}

/// Everything one Vidur question needs: the question, meetings in scope, history and answer settings.
public struct VidurTieredRequest: Sendable {
    public let question: String
    public let sources: [VidurSourceMeeting]
    /// Saved structured data for the current meeting. Pass nil for series and all-meeting scopes.
    public let facts: VidurMeetingFacts?
    public let length: VidurAnswerLength
    /// False while minutes are being generated, so the language model is not loaded.
    public let allowRefinement: Bool
    /// Minutes of other meetings in scope. They feed deep answers but not the instant structured tier.
    public let additionalFacts: [VidurMeetingFacts]
    /// Up to the last four question and answer pairs, so follow-ups such as "aur Neha ne?" work.
    public let history: [VidurChatTurn]
    /// True when the user turned off deep answers in Settings.
    public let userDisabledRefinement: Bool
    /// Names the user goes by, so "my tasks" and "what do I owe" find their own tasks.
    public let selfNames: [String]
    /// Wider searches tried in order when this meeting has not happened yet or cannot answer.
    public let widerScopes: [VidurWiderScope]

    public init(question: String, sources: [VidurSourceMeeting], facts: VidurMeetingFacts?,
                length: VidurAnswerLength, allowRefinement: Bool = true,
                additionalFacts: [VidurMeetingFacts] = [], history: [VidurChatTurn] = [],
                userDisabledRefinement: Bool = false, selfNames: [String] = [UserProfile.defaultLocalName],
                widerScopes: [VidurWiderScope] = []) {
        self.question = question
        self.sources = sources
        self.facts = facts
        self.length = length
        self.allowRefinement = allowRefinement && !userDisabledRefinement
        self.additionalFacts = additionalFacts
        self.history = history
        self.userDisabledRefinement = userDisabledRefinement
        self.selfNames = selfNames
        self.widerScopes = widerScopes
    }
}

/// Everything the deep answer tier needs.
public struct VidurRefineInput: Sendable {
    public let question: String
    public let sources: [VidurSourceMeeting]
    public let facts: [VidurMeetingFacts]
    public let history: [VidurChatTurn]
    public let length: VidurAnswerLength
    public let selfNames: [String]
    /// Receives the reply as the model writes it. Nil when nobody is watching.
    public let onPartial: (@Sendable (String) -> Void)?
}

/// Everything the "say it naturally" step needs. The verified text comes from the saved minutes.
public struct VidurRephraseInput: Sendable {
    public let question: String
    public let sources: [VidurSourceMeeting]
    public let facts: [VidurMeetingFacts]
    public let history: [VidurChatTurn]
    public let selfNames: [String]
    public let verifiedText: String
    public let onPartial: (@Sendable (String) -> Void)?
}

/// Seams for the model-backed tier so tests run without a model.
public struct VidurTieredHooks: Sendable {
    /// Writing a cited answer takes a model load (first question only), about three seconds of prefill and
    /// up to 160 tokens of output, so the deadline is generous. Words stream to the screen meanwhile.
    public static let defaultRefineTimeout: TimeInterval = 20

    public var refinementAvailable: @Sendable () async -> Bool
    /// True when the model is loaded and the device is cool, so a quick answer can be reworded in a few seconds.
    public var rephraseAvailable: @Sendable () async -> Bool
    /// Says the verified quick answer naturally. Returns nil when the model could not do it faithfully.
    public var rephrase: @Sendable (_ input: VidurRephraseInput) async throws -> String?
    public var refine: @Sendable (_ input: VidurRefineInput) async throws -> VidurAnswer
    /// Seconds before the deep answer is abandoned and the quick answer is kept.
    public var refineTimeout: TimeInterval

    public init(refinementAvailable: @escaping @Sendable () async -> Bool,
                refineTimeout: TimeInterval = VidurTieredHooks.defaultRefineTimeout,
                rephraseAvailable: @escaping @Sendable () async -> Bool = { false },
                rephrase: @escaping @Sendable (VidurRephraseInput) async throws -> String? = { _ in nil },
                refine: @escaping @Sendable (VidurRefineInput) async throws -> VidurAnswer) {
        self.refinementAvailable = refinementAvailable
        self.refineTimeout = refineTimeout
        self.rephraseAvailable = rephraseAvailable
        self.rephrase = rephrase
        self.refine = refine
    }

    public static let live = VidurTieredHooks(
        refinementAvailable: {
            if AppleIntelligenceAnswerer.isAvailable { return true }
            return await VidurTieredAnswerService.isModelInstalled()
        },
        rephraseAvailable: {
            await VidurTieredAnswerService.rephraseIsFast()
        },
        rephrase: { input in
            try await VidurTieredAnswerService.liveRephrase(input)
        },
        refine: { input in
            try await VidurTieredAnswerService.liveRefine(input)
        })
}

/// Lets a growing reply reach the screen word by word instead of character by character.
final class VidurStreamGate: @unchecked Sendable {
    private let lock = NSLock()
    private var last = ""

    func shouldEmit(_ text: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !text.isEmpty, text != last else { return false }
        let tail = text.last ?? " "
        let boundary = tail == " " || ".,;:!?\u{0964}".contains(tail)
        guard boundary || text.count - last.count >= 8 else { return false }
        last = text
        return true
    }
}
