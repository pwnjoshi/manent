import Foundation

/// How often a meeting that Vidur schedules repeats.
public enum VidurRepeat: String, Sendable, Equatable {
    case daily, weekly, biweekly, monthly

    public var title: String {
        switch self {
        case .daily: return "every day"
        case .weekly: return "every week"
        case .biweekly: return "every 2 weeks"
        case .monthly: return "every month"
        }
    }
}

/// A meeting Vidur understood from a sentence such as "schedule a design review tomorrow at 4 with Maya".
public struct VidurScheduleDraft: Sendable, Equatable {
    public var title: String
    public var start: Date
    public var durationMinutes: Int
    public var people: [String]
    public var repeatRule: VidurRepeat?
    /// True when the user gave no time and Vidur picked one, so the card should say so.
    public var timeAssumed: Bool

    public init(title: String, start: Date, durationMinutes: Int = 30, people: [String] = [],
                repeatRule: VidurRepeat? = nil, timeAssumed: Bool = false) {
        self.title = title
        self.start = start
        self.durationMinutes = durationMinutes
        self.people = people
        self.repeatRule = repeatRule
        self.timeAssumed = timeAssumed
    }

    public var end: Date { start.addingTimeInterval(TimeInterval(durationMinutes * 60)) }
}

/// An action item Vidur understood from "remind Pawan to send the deck by Friday".
public struct VidurActionDraft: Sendable, Equatable {
    public var title: String
    /// Nil means the user themself.
    public var assignee: String?
    public var due: Date?

    public init(title: String, assignee: String? = nil, due: Date? = nil) {
        self.title = title
        self.assignee = assignee
        self.due = due
    }
}

/// Screens Vidur can open.
public enum VidurScreen: String, Sendable, Equatable {
    case home, actions, search, settings

    public var title: String {
        switch self {
        case .home: return "Meetings"
        case .actions: return "Actions"
        case .search: return "Search"
        case .settings: return "Settings"
        }
    }
}

public enum VidurCommand: Sendable, Equatable {
    case scheduleMeeting(VidurScheduleDraft)
    case addAction(VidurActionDraft)
    /// `query` words name the action. They are matched against open actions.
    case completeAction(query: String)
    /// An empty `query` means the meeting Vidur was opened from (or the last one with `preferLast`).
    case openMeeting(query: String, preferLast: Bool)
    case startRecording
    case setImportant(query: String, preferLast: Bool, important: Bool)
    case openScreen(VidurScreen)
}

enum VidurCommandOutcome: Sendable, Equatable {
    case command(VidurCommand)
    /// Looks like a request, but Vidur cannot do it (or needs more detail). The text is the reply.
    case reply(String)
    case none
}

enum VidurCapabilities {
    static let summary = "I can schedule meetings, add and finish actions, open a meeting, start a recording and star a meeting."

    static func cannot(_ verb: String) -> String {
        "I can\u{2019}t \(verb) things yet, so I won\u{2019}t pretend to. " + summary
            + " For this one, open the meeting and use its menu."
    }
}
