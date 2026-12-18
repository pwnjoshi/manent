import Foundation
import Network
import Observation

/// The kind of network the device is on, or offline, with a display name.
public enum ConnectivityKind: String, Sendable, Equatable {
    case offline
    case wifi
    case cellular
    case wired
    case other

    public var displayName: String {
        switch self {
        case .offline: return "Offline"
        case .wifi: return "Wi-Fi"
        case .cellular: return "Cellular"
        case .wired: return "Wired network"
        case .other: return "Network"
        }
    }

    public static func map(isSatisfied: Bool, usesWiFi: Bool = false,
                           usesCellular: Bool = false, usesWired: Bool = false) -> ConnectivityKind {
        guard isSatisfied else { return .offline }
        if usesWiFi { return .wifi }
        if usesCellular { return .cellular }
        if usesWired { return .wired }
        return .other
    }
}

/// The current network: its kind and whether it is expensive (metered) or constrained (Low Data Mode).
public struct ConnectivitySnapshot: Sendable, Equatable {
    public let kind: ConnectivityKind
    public let isExpensive: Bool
    public let isConstrained: Bool

    public init(kind: ConnectivityKind, isExpensive: Bool = false, isConstrained: Bool = false) {
        self.kind = kind
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
    }

    public var isOnline: Bool { kind != .offline }
}

/// Whether a model download may start now, needs a cellular confirmation, or cannot run offline.
public enum DownloadNetworkDecision: Sendable, Equatable {
    case allow
    case confirmCellular
    case offline
}

/// Decides whether a download may proceed; downloads over 100 MB on cellular or metered networks need a yes.
public enum DownloadAccessPolicy {
    public static let largeDownloadThresholdBytes: Int64 = 100_000_000

    public static func decision(for bytes: Int64, connectivity: ConnectivitySnapshot) -> DownloadNetworkDecision {
        guard connectivity.isOnline else { return .offline }
        if bytes > largeDownloadThresholdBytes,
           connectivity.kind == .cellular || connectivity.isExpensive {
            return .confirmCellular
        }
        return .allow
    }
}

/// Publishes the current `ConnectivitySnapshot` from `NWPathMonitor` for views and download checks.
@Observable
@MainActor
public final class ConnectivityMonitor {
    public static let shared = ConnectivityMonitor()

    public private(set) var snapshot = ConnectivitySnapshot(kind: .offline)

    @ObservationIgnored private let monitor: NWPathMonitor
    @ObservationIgnored private let queue = DispatchQueue(label: "com.manent.connectivity", qos: .utility)

    public init(monitor: NWPathMonitor = NWPathMonitor()) {
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let snapshot = ConnectivitySnapshot(
                kind: ConnectivityKind.map(
                    isSatisfied: path.status == .satisfied,
                    usesWiFi: path.usesInterfaceType(.wifi),
                    usesCellular: path.usesInterfaceType(.cellular),
                    usesWired: path.usesInterfaceType(.wiredEthernet)
                ),
                isExpensive: path.isExpensive,
                isConstrained: path.isConstrained
            )
            Task { @MainActor [weak self] in self?.snapshot = snapshot }
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }
}
