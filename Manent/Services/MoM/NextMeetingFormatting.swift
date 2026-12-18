import Foundation

/// How the minutes show the next meeting. The engine keeps the spoken words ("tomorrow", "11am") and, when it could,
/// the date they mean relative to the meeting day. A resolved date is shown as a date ("Thu, 26 Nov"), because
/// "tomorrow" stops being true the day after the meeting; the spoken time is tidied to the device's clock style.
enum NextMeetingFormatting {
    static func text(dateText: String?, timeText: String?, isoDate: String?, fallback: String,
                     locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var parts: [String] = []
        if let date = resolvedDate(isoDate, timeZone: timeZone) {
            var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, timeZone: timeZone)
                .weekday(.abbreviated).day().month(.abbreviated)
            style.timeZone = timeZone
            parts.append(date.formatted(style))
        } else if let spoken = cleaned(dateText) {
            parts.append(spoken)
        }
        if let time = cleaned(timeText) {
            parts.append(clockTime(time, locale: locale) ?? time)
        }
        if !parts.isEmpty { return parts.joined(separator: ", ") }
        return cleaned(fallback) ?? "Not set"
    }

    /// "2026-11-26" at noon in `timeZone`, so the shown day never shifts across a time-zone boundary.
    static func resolvedDate(_ iso: String?, timeZone: TimeZone) -> Date? {
        guard let iso, iso.count == 10 else { return nil }
        let pieces = iso.split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: pieces[0], month: pieces[1], day: pieces[2], hour: 12))
    }

    /// "11am" -> "11:00 AM", "4:30 pm" -> "4:30 PM" (in the locale's style). nil when the text is not a plain time.
    static func clockTime(_ spoken: String, locale: Locale) -> String? {
        let lower = spoken.lowercased().replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: " ", with: "")
        let isPM = lower.hasSuffix("pm")
        guard isPM || lower.hasSuffix("am") else { return nil }
        let digits = lower.dropLast(2).split(separator: ":")
        guard let hourValue = digits.first.flatMap({ Int($0) }), (1...12).contains(hourValue) else { return nil }
        let minute = digits.count > 1 ? Int(digits[1]) ?? -1 : 0
        guard (0...59).contains(minute) else { return nil }
        let hour = (hourValue % 12) + (isPM ? 12 : 0)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let date = calendar.date(from: DateComponents(year: 2000, month: 1, day: 1, hour: hour, minute: minute))
        else { return nil }
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: calendar.timeZone)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    private static func cleaned(_ value: String?) -> String? {
        let text = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }
}
