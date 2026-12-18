import Foundation

/// Recording quality setting and the AAC bit rate it records at.
public enum AudioQuality: String, Codable, CaseIterable, Sendable {
    case standard = "standard" // 64 kbps AAC mono, 44.1 kHz
    case high = "high"         // 128 kbps AAC stereo/mono, 44.1 kHz

    public var displayName: String {
        switch self {
        case .standard: return "Standard (64 kbps)"
        case .high: return "High Fidelity (128 kbps)"
        }
    }

    public var bitRate: Int {
        switch self {
        case .standard: return 64_000
        case .high: return 128_000
        }
    }

    public var sampleRate: Double {
        switch self {
        case .standard: return 44_100.0
        case .high: return 44_100.0
        }
    }

    public var fileExtension: String { "m4a" }

    public var storageEstimatePerHour: String {
        switch self {
        case .standard: return "~28 MB / hour"
        case .high: return "~57 MB / hour"
        }
    }
}
