import Foundation

/// How far back the all-minutes export reaches.
enum ExportAllRange: String, CaseIterable, Identifiable {
    case allTime
    case lastYear
    case lastMonth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allTime: return "All Time"
        case .lastYear: return "Last 12 Months"
        case .lastMonth: return "Last 30 Days"
        }
    }

    func cutoff(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .allTime: return nil
        case .lastYear: return calendar.date(byAdding: .month, value: -12, to: now)
        case .lastMonth: return calendar.date(byAdding: .day, value: -30, to: now)
        }
    }
}

/// Selects meetings whose minutes are final (minutes exist and no edit invalidated them).
enum ExportAllSelection {
    static func isFinalized(_ meeting: Meeting) -> Bool {
        meeting.summary != nil && meeting.minutesNeedFinalization != true
    }

    static func meetings(from all: [Meeting], range: ExportAllRange, now: Date = Date()) -> [Meeting] {
        let cutoff = range.cutoff(now: now)
        return all
            .filter { isFinalized($0) }
            .filter { meeting in
                guard let cutoff else { return true }
                return meeting.createdAt >= cutoff
            }
            .sorted { $0.createdAt < $1.createdAt }
    }
}
