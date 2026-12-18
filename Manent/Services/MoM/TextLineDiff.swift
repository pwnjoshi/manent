import Foundation

/// Line-by-line difference between two texts, used to compare versions of the minutes.
///
/// A longest-common-subsequence diff over trimmed, non-empty lines. Minutes are a few hundred lines
/// at most, so the O(n·m) table is small.
enum TextLineDiff {
    /// One line of the diff: kept, taken out or put in.
    enum Change: Equatable {
        case same(String)
        case removed(String)
        case added(String)
    }

    /// One changed passage: the lines taken out and the lines put in, side by side.
    struct Hunk: Equatable, Identifiable {
        let id: Int
        var removed: [String]
        var added: [String]
    }

    static func changes(from old: String, to new: String) -> [Change] {
        let a = lines(old)
        let b = lines(new)
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        if !a.isEmpty && !b.isEmpty {
            for i in stride(from: a.count - 1, through: 0, by: -1) {
                for j in stride(from: b.count - 1, through: 0, by: -1) {
                    table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
                }
            }
        }
        var result: [Change] = []
        var i = 0
        var j = 0
        while i < a.count && j < b.count {
            if a[i] == b[j] {
                result.append(.same(a[i])); i += 1; j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                result.append(.removed(a[i])); i += 1
            } else {
                result.append(.added(b[j])); j += 1
            }
        }
        while i < a.count { result.append(.removed(a[i])); i += 1 }
        while j < b.count { result.append(.added(b[j])); j += 1 }
        return result
    }

    /// Consecutive removals and additions grouped into passages; unchanged lines are dropped.
    static func hunks(from old: String, to new: String) -> [Hunk] {
        var hunks: [Hunk] = []
        var current: Hunk?
        for change in changes(from: old, to: new) {
            switch change {
            case .same:
                if let open = current { hunks.append(open); current = nil }
            case .removed(let line):
                if current == nil { current = Hunk(id: hunks.count, removed: [], added: []) }
                current?.removed.append(line)
            case .added(let line):
                if current == nil { current = Hunk(id: hunks.count, removed: [], added: []) }
                current?.added.append(line)
            }
        }
        if let open = current { hunks.append(open) }
        return hunks
    }

    private static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
