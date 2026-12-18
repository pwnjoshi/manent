import Foundation

/// Shared text formatting for sizes, timecodes and durations, so every screen shows them the same way.
enum Formatters {
    /// A file or memory size, e.g. "1.2 GB". Negative counts show as zero.
    static func bytes(_ count: Int64, countStyle: ByteCountFormatter.CountStyle = .file) -> String {
        ByteCountFormatter.string(fromByteCount: max(count, 0), countStyle: countStyle)
    }

    /// Minutes and seconds with no hour field, e.g. "07:05" or "75:03". `padMinutes: false` gives "7:05".
    static func timecode(_ time: TimeInterval, padMinutes: Bool = true) -> String {
        let total = wholeSeconds(time)
        return String(format: padMinutes ? "%02d:%02d" : "%d:%02d", total / 60, total % 60)
    }

    /// "mm:ss" under an hour and "h:mm:ss" from an hour on. `padHours` gives "01:02:03";
    /// `alwaysShowHours` keeps the hour field under an hour too.
    static func clock(_ time: TimeInterval, padHours: Bool = false, padMinutes: Bool = true,
                      alwaysShowHours: Bool = false) -> String {
        let total = wholeSeconds(time)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        guard hours > 0 || alwaysShowHours else {
            return String(format: padMinutes ? "%02d:%02d" : "%d:%02d", minutes, seconds)
        }
        return String(format: padHours ? "%02d:%02d:%02d" : "%d:%02d:%02d", hours, minutes, seconds)
    }

    /// Whole seconds, treating negative and non-finite times as zero.
    static func wholeSeconds(_ time: TimeInterval) -> Int {
        guard time.isFinite, time > 0 else { return 0 }
        return Int(min(time, Double(Int32.max)))
    }
}
