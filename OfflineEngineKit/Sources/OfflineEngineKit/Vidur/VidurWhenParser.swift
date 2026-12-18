import Foundation

struct VidurWhen {
    var day: Date?
    var hour: Int?
    var minute = 0
    /// Set for "in 2 hours" style requests.
    var absolute: Date?
}

enum VidurWhenParser {
    static let weekdays: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
        "mon": 2, "tue": 3, "tues": 3, "wed": 4, "thu": 5, "thur": 5, "thurs": 5, "fri": 6,
        "somvar": 2, "somwar": 2, "mangalvar": 3, "mangalwar": 3, "budhvar": 4, "budhwar": 4,
        "guruvar": 5, "guruwar": 5, "brihaspativar": 5, "shukravar": 6, "shukrawar": 6,
        "shanivar": 7, "shaniwar": 7, "ravivar": 1, "raviwar": 1
    ]
    static let months: [String: Int] = [
        "january": 1, "february": 2, "march": 3, "april": 4, "may": 5, "june": 6, "july": 7, "august": 8,
        "september": 9, "october": 10, "november": 11, "december": 12,
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "sept": 9,
        "oct": 10, "nov": 11, "dec": 12
    ]

    private static var weekdayAlternation: String {
        weekdays.keys.sorted { $0.count > $1.count }.joined(separator: "|")
    }
    private static var monthAlternation: String {
        months.keys.sorted { $0.count > $1.count }.joined(separator: "|")
    }

    // MARK: Repeat and duration

    static func takeRepeat(from text: inout String) -> VidurRepeat? {
        if VidurRx.take(#"\b(?:every\s+other\s+week|every\s+(?:2|two)\s+weeks|fortnightly|bi-?weekly)\b"#, from: &text) != nil {
            return .biweekly
        }
        if VidurRx.take(#"\b(?:every\s+(?:single\s+)?day|daily|everyday|har\s+din|har\s+roz|roz)\b"#, from: &text) != nil {
            return .daily
        }
        if VidurRx.take(#"\b(?:every\s+week|weekly|har\s+(?:hafte|hafta|week))\b"#, from: &text) != nil {
            return .weekly
        }
        if VidurRx.take(#"\b(?:every\s+month|monthly|har\s+(?:mahine|month))\b"#, from: &text) != nil {
            return .monthly
        }
        if let captures = VidurRx.take(#"\bevery\s+("# + weekdayAlternation + #")\b"#, from: &text) {
            text += " " + captures[1]
            return .weekly
        }
        return nil
    }

    /// Minutes, from "for 45 minutes", "an hour long", "1 hour meeting" and "30 min call".
    static func takeDuration(from text: inout String) -> Int? {
        if VidurRx.take(#"\b(?:for\s+)?half\s+an?\s+hour\b"#, from: &text) != nil { return 30 }
        if VidurRx.take(#"\bfor\s+(?:an?|one)\s+hour\b"#, from: &text) != nil { return 60 }
        if let captures = VidurRx.take(#"\bfor\s+(?:about\s+)?(\d{1,3}(?:\.\d)?)\s*(hours?|hrs?|h|minutes?|mins?|m)\b"#, from: &text) {
            return minutes(value: captures[1], unit: captures[2])
        }
        if let captures = VidurRx.take(#"\b(\d{1,3}(?:\.\d)?)[\s-]*(hours?|hrs?|minutes?|mins?)[\s-]*(?:long\s+)?(?=meeting|call|sync|session|catch|review|stand)"#, from: &text) {
            return minutes(value: captures[1], unit: captures[2])
        }
        if let captures = VidurRx.take(#"\b(\d{1,3}(?:\.\d)?)\s*(minutes?|mins?|ghante|ghanta|hours?)\s*(?:ke\s+liye|ka|tak)\b"#, from: &text) {
            return minutes(value: captures[1], unit: captures[2])
        }
        return nil
    }

    private static func minutes(value: String, unit: String) -> Int? {
        guard let number = Double(value), number > 0 else { return nil }
        let lowered = unit.lowercased()
        let isHours = lowered.hasPrefix("h") || lowered.hasPrefix("ghant")
        let total = Int((isHours ? number * 60 : number).rounded())
        return max(5, min(total, 12 * 60))
    }

    // MARK: Date and time

    static func extract(from text: inout String, now: Date, calendar: Calendar) -> VidurWhen {
        var when = VidurWhen()
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }

        // Period of day first, so "5 baje" after "shaam" becomes 17:00.
        var period: String?
        if let captures = VidurRx.take(#"\b(?:in\s+the\s+|this\s+)?(morning|subah|afternoon|dopahar|evening|shaam|night|raat|tonight)\b"#, from: &text) {
            period = captures[1].lowercased()
            if period == "tonight" { when.day = today }
        }

        extractTime(from: &text, period: period, into: &when)
        if when.hour == nil, let period {
            switch period {
            case "morning", "subah": when.hour = 9
            case "afternoon", "dopahar": when.hour = 14
            case "evening", "shaam": when.hour = 18
            default: when.hour = 20
            }
        }

        if let captures = VidurRx.take(#"\bin\s+(\d{1,3})\s*(minutes?|mins?|hours?|hrs?|days?|weeks?)\b"#, from: &text) {
            let value = Int(captures[1]) ?? 0
            let unit = captures[2].lowercased()
            if unit.hasPrefix("min") {
                when.absolute = now.addingTimeInterval(TimeInterval(value * 60))
            } else if unit.hasPrefix("h") {
                when.absolute = now.addingTimeInterval(TimeInterval(value * 3600))
            } else if unit.hasPrefix("d") {
                when.day = day(value)
            } else {
                when.day = day(value * 7)
            }
            return when
        }
        if VidurRx.take(#"\b(?:day\s+after\s+tomorrow|parso|parson|parsoon)\b"#, from: &text) != nil {
            when.day = day(2)
        } else if VidurRx.take(#"\b(?:tomorrow|tmrw|tmr|kal)\b"#, from: &text) != nil {
            when.day = day(1)
        } else if VidurRx.take(#"\b(?:today|aaj)\b"#, from: &text) != nil {
            when.day = day(0)
        } else if let captures = VidurRx.take(#"\b(?:on\s+)?(?:(this|next|coming)\s+)?("# + weekdayAlternation + #")\b"#, from: &text),
                  let target = weekdays[captures[2].lowercased()] {
            when.day = nextWeekday(target, qualifier: captures[1].lowercased(), today: today, calendar: calendar)
        } else if let captures = VidurRx.take(#"\b(?:on\s+)?(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?("# + monthAlternation + #")\b"#, from: &text),
                  let date = monthDay(month: captures[2], day: captures[1], today: today, calendar: calendar) {
            when.day = date
        } else if let captures = VidurRx.take(#"\b(?:on\s+)?("# + monthAlternation + #")\s+(\d{1,2})(?:st|nd|rd|th)?\b"#, from: &text),
                  let date = monthDay(month: captures[1], day: captures[2], today: today, calendar: calendar) {
            when.day = date
        } else if let captures = VidurRx.take(#"\bon\s+(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)\b"#, from: &text),
                  let dayNumber = Int(captures[1]), (1...31).contains(dayNumber) {
            var components = calendar.dateComponents([.year, .month], from: today)
            components.day = dayNumber
            if let date = calendar.date(from: components) {
                if date < today, let later = calendar.date(byAdding: .month, value: 1, to: date) {
                    when.day = later
                } else {
                    when.day = date
                }
            }
        } else if VidurRx.take(#"\bnext\s+week\b"#, from: &text) != nil {
            when.day = nextWeekday(2, qualifier: "", today: today, calendar: calendar)
        } else if VidurRx.take(#"\b(?:end\s+of\s+(?:the\s+)?day|eod)\b"#, from: &text) != nil {
            when.day = day(0)
            if when.hour == nil { when.hour = 18 }
        } else if VidurRx.take(#"\b(?:end\s+of\s+(?:the\s+)?week|eow)\b"#, from: &text) != nil {
            when.day = nextWeekday(6, qualifier: "this", today: today, calendar: calendar)
        }
        return when
    }

    private static func extractTime(from text: inout String, period: String?, into when: inout VidurWhen) {
        if let captures = VidurRx.take(#"(?:\b(?:at|@|by|around|from)\s+)?\b(\d{1,2})(?:[:.](\d{2}))?\s*([ap])\.?m\b\.?"#, from: &text),
           let hour = Int(captures[1]) {
            let meridiem = captures[3].lowercased().first
            if let resolved = resolveHour(hour, meridiem: meridiem, period: period) {
                when.hour = resolved
                when.minute = min(59, Int(captures[2]) ?? 0)
            }
            return
        }
        if let captures = VidurRx.take(#"(?:\b(?:at|@|by|around|from)\s+)?\b(\d{1,2}):(\d{2})\b"#, from: &text),
           let hour = Int(captures[1]), let minute = Int(captures[2]), minute < 60 {
            if let resolved = resolveHour(hour, meridiem: nil, period: period) {
                when.hour = resolved
                when.minute = minute
            }
            return
        }
        if let captures = VidurRx.take(#"\b(?:at|@|around)\s+(\d{1,2})(?![\d:])(?!\s*(?:minutes?|mins?|hours?|hrs?|days?|weeks?|%))(?:\s*o'?clock)?\b"#, from: &text),
           let hour = Int(captures[1]) {
            if let resolved = resolveHour(hour, meridiem: nil, period: period) { when.hour = resolved }
            return
        }
        if let captures = VidurRx.take(#"\b(\d{1,2})\s*baje\b"#, from: &text), let hour = Int(captures[1]) {
            if let resolved = resolveHour(hour, meridiem: nil, period: period) { when.hour = resolved }
            return
        }
        if VidurRx.take(#"\b(?:noon|midday)\b"#, from: &text) != nil { when.hour = 12; return }
        if VidurRx.take(#"\bmidnight\b"#, from: &text) != nil { when.hour = 0 }
    }

    /// "4" means 4 PM, "9" means 9 AM, unless AM/PM or a time of day says otherwise.
    static func resolveHour(_ hour: Int, meridiem: Character?, period: String?) -> Int? {
        if let meridiem {
            guard (1...12).contains(hour) else { return hour < 24 ? hour : nil }
            if meridiem == "a" { return hour == 12 ? 0 : hour }
            return hour == 12 ? 12 : hour + 12
        }
        guard hour >= 0, hour <= 23 else { return nil }
        if hour == 0 || hour >= 13 { return hour }
        switch period ?? "" {
        case "morning", "subah":
            return hour == 12 ? 0 : hour
        case "afternoon", "dopahar", "evening", "shaam", "night", "raat", "tonight":
            return hour == 12 ? 12 : hour + 12
        default:
            break
        }
        if hour >= 8 && hour <= 11 { return hour }
        return hour == 12 ? 12 : hour + 12
    }

    private static func nextWeekday(_ target: Int, qualifier: String, today: Date, calendar: Calendar) -> Date {
        let current = calendar.component(.weekday, from: today)
        var delta = (target - current + 7) % 7
        if delta == 0 { delta = qualifier == "this" ? 0 : 7 }
        var date = calendar.date(byAdding: .day, value: delta, to: today) ?? today
        if qualifier == "next", calendar.isDate(date, equalTo: today, toGranularity: .weekOfYear) {
            date = calendar.date(byAdding: .day, value: 7, to: date) ?? date
        }
        return date
    }

    private static func monthDay(month: String, day: String, today: Date, calendar: Calendar) -> Date? {
        guard let monthNumber = months[month.lowercased()], let dayNumber = Int(day), (1...31).contains(dayNumber) else {
            return nil
        }
        var components = DateComponents()
        components.year = calendar.component(.year, from: today)
        components.month = monthNumber
        components.day = dayNumber
        guard var date = calendar.date(from: components) else { return nil }
        if date < today, let next = calendar.date(byAdding: .year, value: 1, to: date) { date = next }
        return date
    }

    // MARK: Resolving

    /// The start of a meeting. Without a time the user hears the assumption on the card.
    static func resolveStart(_ when: VidurWhen, now: Date, calendar: Calendar) -> (date: Date, assumed: Bool) {
        if let absolute = when.absolute { return (absolute, false) }
        var hour = when.hour
        var minute = when.minute
        var assumed = false
        if hour == nil {
            if when.day == nil {
                let parts = calendar.dateComponents([.year, .month, .day, .hour], from: now)
                let floor = calendar.date(from: parts) ?? now
                return (calendar.date(byAdding: .hour, value: 1, to: floor) ?? now.addingTimeInterval(3600), true)
            }
            hour = 10
            minute = 0
            assumed = true
        }
        let base = when.day ?? calendar.startOfDay(for: now)
        var result = calendar.date(bySettingHour: hour ?? 10, minute: minute, second: 0, of: base) ?? base
        if when.day == nil, result <= now {
            result = calendar.date(byAdding: .day, value: 1, to: result) ?? result
        }
        return (result, assumed)
    }

    /// A due date for an action. Nil when the user named no day or time.
    static func resolveDue(_ when: VidurWhen, now: Date, calendar: Calendar) -> Date? {
        if let absolute = when.absolute { return absolute }
        guard when.day != nil || when.hour != nil else { return nil }
        let base = when.day ?? calendar.startOfDay(for: now)
        var result = calendar.date(bySettingHour: when.hour ?? 18, minute: when.hour == nil ? 0 : when.minute,
                                   second: 0, of: base) ?? base
        if when.day == nil, result <= now {
            result = calendar.date(byAdding: .day, value: 1, to: result) ?? result
        }
        return result
    }
}
