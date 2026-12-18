import AVFoundation
import Foundation

/// Frame count and duration of a meeting's main audio file that passed validation.
public struct CanonicalRecordingInfo: Sendable, Equatable {
    public let frameCount: Int64
    public let duration: TimeInterval

    public init(frameCount: Int64, duration: TimeInterval) {
        self.frameCount = frameCount
        self.duration = duration
    }
}

/// Why a stopped recording's audio file cannot be trusted: missing, unreadable, empty or with a bad duration.
public enum CanonicalRecordingValidationError: LocalizedError, Sendable, Equatable {
    case fileMissing
    case unreadableAudio
    case emptyAudio
    case invalidDuration

    public var errorDescription: String? {
        switch self {
        case .fileMissing:
            return String(localized: "The recording stopped, but the audio file is missing. The meeting was not marked as saved.")
        case .unreadableAudio:
            return String(localized: "The recording stopped, but the audio file could not be opened. The file was preserved for recovery.")
        case .emptyAudio:
            return String(localized: "The recording stopped, but the audio file contains no frames. The file was preserved for recovery.")
        case .invalidDuration:
            return String(localized: "The recording stopped, but its audio duration is invalid. The file was preserved for recovery.")
        }
    }
}

/// Opens a recording's audio file and checks it has frames and a finite duration; used by recording recovery.
public enum CanonicalRecordingValidator {
    public static func validate(
        _ url: URL,
        fileManager: FileManager = .default
    ) throws -> CanonicalRecordingInfo {
        guard fileManager.fileExists(atPath: url.path) else {
            throw CanonicalRecordingValidationError.fileMissing
        }
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw CanonicalRecordingValidationError.unreadableAudio
        }
        let frameCount = Int64(file.length)
        guard frameCount > 0 else {
            throw CanonicalRecordingValidationError.emptyAudio
        }
        let sampleRate = file.processingFormat.sampleRate
        let duration = Double(frameCount) / sampleRate
        guard sampleRate > 0, duration.isFinite, duration > 0 else {
            throw CanonicalRecordingValidationError.invalidDuration
        }
        return CanonicalRecordingInfo(frameCount: frameCount, duration: duration)
    }
}
