import Foundation

/// Pure filtering and de-duplication for the local people directory.
enum ContactsDirectory {
    private static let palette = ["#30B0C7", "#FF9500", "#FF2D55", "#AF52DE", "#34C759"]

    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func richness(_ speaker: Speaker) -> Int {
        let emailScore = (speaker.email ?? "").isEmpty ? 0 : 1000
        return emailScore + speaker.meetings.count
    }

    /// Named people (voice labels such as "Speaker 1" are excluded), one per name, filtered by `query`.
    @MainActor
    static func people(from speakers: [Speaker], query: String) -> [Speaker] {
        let needle = key(query)
        var chosen: [String: Speaker] = [:]
        for speaker in speakers {
            let name = key(speaker.name)
            if name.isEmpty || MeetingPeopleEditor.isGenericVoice(speaker) { continue }
            if !needle.isEmpty {
                let email = (speaker.email ?? "").lowercased()
                let role = (speaker.role ?? "").lowercased()
                if !name.contains(needle) && !email.contains(needle) && !role.contains(needle) { continue }
            }
            if let current = chosen[name] {
                if richness(speaker) > richness(current) { chosen[name] = speaker }
            } else {
                chosen[name] = speaker
            }
        }
        return chosen.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func color(forCount count: Int) -> String {
        palette[count % palette.count]
    }

    static func cleaned(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
