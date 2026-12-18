import Foundation

/// Transcript playback speeds: the order the speed button cycles through and how each is labelled.
public enum PlaybackRate {
    /// Speeds the page offers, in order.
    public static let playbackRates: [Float] = [1.0, 1.5, 2.0]

    /// "1×", "1.5×", "2×".
    public static func rateLabel(_ rate: Float) -> String {
        let rounded = rate.rounded()
        let number = abs(rate - rounded) < 0.01 ? String(Int(rounded)) : String(format: "%g", rate)
        return number + "\u{00D7}"
    }

    /// The speed after `rate` when the speed button is tapped. Unknown speeds return to 1×.
    public static func nextRate(after rate: Float) -> Float {
        guard let index = playbackRates.firstIndex(where: { abs($0 - rate) < 0.05 }) else { return 1.0 }
        return playbackRates[(index + 1) % playbackRates.count]
    }
}
