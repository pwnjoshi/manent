import Foundation
import AVFoundation

/// Lifecycle states of the audio recording engine
public enum RecordingState: String, Codable, Sendable, Equatable {
    case idle
    case preparing
    case recording
    case paused
    case interrupted
    case stopping
    case stopped
    case stoppedUnsaved
    case saveFailed
    case saved
}

/// What interrupted a recording: an audio session interruption or a media services reset.
public enum RecordingInterruptionCode: String, Codable, Sendable, Equatable {
    case audioSession
    case mediaServicesReset
}

/// One interruption reported by the recorder, with whether it has ended and recording can resume.
public struct RecordingInterruptionEvent: Sendable, Equatable {
    public let code: RecordingInterruptionCode
    public let canResume: Bool
    public let hasEnded: Bool

    public init(code: RecordingInterruptionCode, canResume: Bool, hasEnded: Bool = false) {
        self.code = code
        self.canResume = canResume
        self.hasEnded = hasEnded
    }
}

/// Errors thrown by the audio recording service
public enum AudioRecordingError: LocalizedError, Sendable, Equatable {
    case permissionDenied
    case audioSessionSetupFailed(String)
    case engineStartFailed(String)
    case inputNodeUnavailable
    case fileCreationFailed(String)
    case recoveryRequired
    case invalidState(String)
    case recordingFailed(String)
    
    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return String(localized: "Microphone permission was denied by the user.")
        case .audioSessionSetupFailed(let reason):
            return String(localized: "Failed to configure audio session: \(reason)")
        case .engineStartFailed(let reason):
            return String(localized: "AVAudioEngine failed to start: \(reason)")
        case .inputNodeUnavailable:
            return String(localized: "Audio input node is not available on this device.")
        case .fileCreationFailed(let reason):
            return String(localized: "Could not create destination audio file: \(reason)")
        case .recoveryRequired:
            return String(localized: "An earlier recording is still safe on this iPhone and must be recovered before recording again.")
        case .invalidState(let reason):
            return String(localized: "Invalid recording state operation: \(reason)")
        case .recordingFailed(let reason):
            return String(localized: "Recording session encountered an error: \(reason)")
        }
    }
}

/// Protocol defining the contract for meeting audio capture
public protocol AudioRecordingServiceProtocol: AnyObject, Sendable {
    /// Current state of the recorder
    var state: RecordingState { get }
    
    /// Total duration of active recorded audio (excluding paused time)
    var currentDuration: TimeInterval { get }
    
    /// Real-time 60Hz stream of normalized linear audio power levels (0.0 to 1.0)
    var audioMeterStream: AsyncStream<Float> { get }
    var audioBufferStream: AsyncStream<AVAudioPCMBuffer> { get }
    var interruptionStream: AsyncStream<RecordingInterruptionEvent> { get }
    
    /// Starts recording and writing audio to the specified destination URL
    func startRecording(destinationURL: URL) async throws
    
    /// Pauses the active recording session without finalizing the file
    func pauseRecording() throws
    
    /// Resumes a paused recording session
    func resumeRecording() throws
    
    /// Stops recording, flushes buffers, closes audio file, and returns the final file URL
    func stopRecording() async throws -> URL
    
    /// Cancels recording and deletes the partially recorded audio file
    func cancelRecording() throws
}

public extension AudioRecordingServiceProtocol {
    var audioBufferStream: AsyncStream<AVAudioPCMBuffer> {
        AsyncStream { $0.finish() }
    }

    var interruptionStream: AsyncStream<RecordingInterruptionEvent> {
        AsyncStream { $0.finish() }
    }
}
