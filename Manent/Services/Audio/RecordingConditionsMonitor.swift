import AVFoundation
import CallKit
import Foundation
import Observation
import UIKit

/// Watches the things that can spoil a recording while it runs and turns them into notices for the
/// recording screen:
///
/// - the microphone changed (for example AirPods disconnected),
/// - no sound for 30 seconds,
/// - battery at 10 % or less and not charging,
/// - storage for less than about 15 minutes of recording,
/// - whether a pause came from a phone call (`isOnCall`).
///
/// Every notice is shown at most once per recording, except "no sound", which can return after
/// sound has been heard again. The monitor only observes; it never stops or changes the recording.
@MainActor
@Observable
final class RecordingConditionsMonitor {
    /// A notice shown as a banner across the top of the recording screen.
    enum Banner: Equatable {
        case microphoneChanged(previous: String, current: String)
        case noSound
    }

    /// A notice that asks the person to decide something, shown as an alert.
    enum Decision: Equatable, Identifiable {
        case lowBattery(percent: Int)
        case lowStorage(minutesLeft: Int)

        var id: String {
            switch self {
            case .lowBattery: return "battery"
            case .lowStorage: return "storage"
            }
        }
    }

    private(set) var banner: Banner?
    var decision: Decision?

    /// Seconds without sound before "We can't hear anything" shows.
    static let silenceLimit: TimeInterval = 30
    /// Meter level (0...1, where 0 is -60 dB) below which the room counts as silent.
    static let silenceLevel: Float = 0.04
    /// Battery fraction at which the low-battery decision shows.
    static let batteryLimit: Float = 0.10
    /// Minutes of recording space at which the low-storage decision shows.
    static let storageLimitMinutes = 15
    /// Conservative bytes per minute of recording: the saved audio plus the rolling chunks kept for processing.
    static let bytesPerMinute: Int64 = 3 * 1_024 * 1_024

    @ObservationIgnored private var lastSound = Date()
    @ObservationIgnored private var warnedBattery = false
    @ObservationIgnored private var warnedStorage = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private let callObserver = CXCallObserver()

    /// True while a phone or FaceTime call is in progress, so a pause can say "Paused for your call".
    var isOnCall: Bool {
        callObserver.calls.contains { !$0.hasEnded }
    }

    func start() {
        stop()
        lastSound = Date()
        UIDevice.current.isBatteryMonitoringEnabled = true
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                            queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            let previousName = previous?.inputs.first?.portName ?? previous?.outputs.first?.portName
            MainActor.assumeIsolated { self?.routeChanged(reason: reason, previousName: previousName) }
        })
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.checkBattery()
                self?.checkStorage()
                do { try await Task.sleep(for: .seconds(30)) } catch { break }
            }
        }
    }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        pollTask?.cancel()
        pollTask = nil
    }

    func dismissBanner() {
        banner = nil
    }

    /// Feed every meter reading while recording. `isCapturing` is false while paused.
    func observe(level: Float, isCapturing: Bool, now: Date = Date()) {
        guard isCapturing else {
            lastSound = now
            if banner == .noSound { banner = nil }
            return
        }
        if level > Self.silenceLevel {
            lastSound = now
            if banner == .noSound { banner = nil }
        } else if now.timeIntervalSince(lastSound) >= Self.silenceLimit, banner == nil {
            banner = .noSound
        }
    }

    /// The input the recording is using now, e.g. "iPhone Microphone".
    var currentInputName: String {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "iPhone Microphone"
    }

    // MARK: Checks

    private func routeChanged(reason: AVAudioSession.RouteChangeReason?, previousName: String?) {
        guard reason == .oldDeviceUnavailable, let previousName else { return }
        banner = .microphoneChanged(previous: previousName, current: currentInputName)
    }

    private func checkBattery() {
        let device = UIDevice.current
        guard !warnedBattery, device.batteryState == .unplugged,
              device.batteryLevel >= 0, device.batteryLevel <= Self.batteryLimit else { return }
        warnedBattery = true
        decision = .lowBattery(percent: Int((device.batteryLevel * 100).rounded()))
    }

    private func checkStorage() {
        guard !warnedStorage,
              let values = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let available = values.volumeAvailableCapacityForImportantUsage else { return }
        let minutes = Int(available / Self.bytesPerMinute)
        guard minutes <= Self.storageLimitMinutes else { return }
        warnedStorage = true
        decision = .lowStorage(minutesLeft: max(0, minutes))
    }
}
