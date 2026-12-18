import SwiftUI
import SwiftData
import OfflineEngineKit
import UIKit
import EventKit
import UserNotifications

/// "Offline models" settings: download, check and delete the on-device analysis models.
@MainActor
struct OfflineAnalysisModelsView: View {
    @Environment(\.appEnvironment) private var services
    @Environment(\.scenePhase) private var scenePhase
    @State private var profiles: [ModelProfile] = []
    @State private var readiness: [String: ModelReadiness] = [:]
    @State private var operation: Task<Void, Never>?
    @State private var activeModelID: String?
    @State private var progressByModel: [String: Double] = [:]
    @State private var message = ""
    private var connectivity: ConnectivityMonitor { services.connectivity }
    @State private var pendingCellularDownload: ModelProfile?
    @State private var pendingDelete: ModelProfile?

    var body: some View {
        List {
            Section {
                Text("Models run privately on this iPhone. Downloads are foreground-only; if iOS pauses one, verified chunks resume when you tap Resume.")
                    .font(.footnote).foregroundStyle(.secondary)
                if connectivity.snapshot.kind == .offline {
                    Label("Connect to the internet to download or repair models.", systemImage: "wifi.slash")
                        .foregroundStyle(.secondary)
                }
                if connectivity.snapshot.isConstrained {
                    Text("Low Data Mode is on. iOS may pause large downloads, but completed verified chunks are kept.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text("Hindi–English accuracy is still being evaluated. Review generated tasks and source quotes before accepting them.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !message.isEmpty { Text(message).font(.footnote) }
            }
            ForEach(profiles) { profile in
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(modelTitle(profile)).font(.headline)
                            Spacer()
                            Text(statusText(profile)).font(.subheadline).foregroundStyle(statusColor(profile))
                        }
                        Text(modelPurpose(profile)).font(.subheadline).foregroundStyle(.secondary)
                        LabeledContent("Size", value: formattedBytes(profile.downloadBytes))
                        if activeModelID == profile.id {
                            ProgressView(value: progressByModel[profile.id] ?? 0)
                            Text("\(Int(((progressByModel[profile.id] ?? 0) * 100).rounded()))%")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        HStack {
                            Button(primaryActionTitle(profile)) {
                                if activeModelID == profile.id { operation?.cancel() }
                                else { requestDownload(profile) }
                            }
                            .disabled(activeModelID != nil && activeModelID != profile.id)
                            if canDelete(profile) {
                                Spacer()
                                Button("Delete", role: .destructive) { pendingDelete = profile }
                                    .disabled(activeModelID != nil)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            NavigationLink("Model licenses") {
                ScrollView { Text(OfflineModelStore.notices).font(.footnote).textSelection(.enabled).padding() }
                    .navigationTitle("Licenses")
            }
        }
        .navigationTitle("Offline models")
        .task {
            do {
                let ids = Set(MeetingAnalysisPipeline.requiredModelIDs + VidurModel.allCases.map(\.rawValue))
                profiles = try OfflineModelStore.profiles().filter { ids.contains($0.id) }
                await refresh()
            } catch { message = error.localizedDescription }
        }
        .alert("Download \(formattedBytes(pendingCellularDownload?.downloadBytes ?? 0)) using cellular data?", isPresented: Binding(
            get: { pendingCellularDownload != nil },
            set: { if !$0 { pendingCellularDownload = nil } }
        )) {
            Button("Cancel", role: .cancel) { pendingCellularDownload = nil }
            Button("Download") {
                if let profile = pendingCellularDownload { performDownload(profile) }
                pendingCellularDownload = nil
            }
        } message: {
            Text("Carrier charges may apply. The download starts only after you confirm.")
        }
        .confirmationDialog("Delete required model?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible) {
            Button("Delete Model", role: .destructive) {
                if let profile = pendingDelete { delete(profile) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("Future analysis will need this model again. Existing meetings keep their audio, transcripts, and minutes.")
        }
        .onDisappear { operation?.cancel() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { operation?.cancel() }
        }
    }

    private func modelTitle(_ profile: ModelProfile) -> String {
        ModelDownloadProgressAccumulator.friendlyName(for: profile.id)
    }

    private func modelPurpose(_ profile: ModelProfile) -> String {
        switch profile.id {
        case "whisper-large": return "Transcript"
        case "diarization": return "Speakers"
        default: return "Minutes & Vidur"
        }
    }

    private func formattedBytes(_ bytes: Int64) -> String { Formatters.bytes(bytes) }

    private func statusText(_ profile: ModelProfile) -> String {
        if activeModelID == profile.id { return "Downloading"
        }
        switch readiness[profile.id] ?? .absent {
        case .absent: return "Needed"
        case .downloading: return "Downloading"
        case .verifying: return "Verifying"
        case .ready: return "Installed"
        case .corrupt: return "Repair needed"
        case .incompatible: return "Update needed"
        }
    }

    private func statusColor(_ profile: ModelProfile) -> Color {
        switch readiness[profile.id] ?? .absent {
        case .ready: return .green
        case .corrupt, .incompatible: return .orange
        default: return .secondary
        }
    }

    private func primaryActionTitle(_ profile: ModelProfile) -> String {
        if activeModelID == profile.id { return "Pause" }
        switch readiness[profile.id] ?? .absent {
        case .ready: return "Verify"
        case .corrupt, .incompatible: return "Repair"
        default:
            if connectivity.snapshot.kind == .offline { return "Retry" }
            return (progressByModel[profile.id] ?? 0) > 0 ? "Resume" : "Download"
        }
    }

    private func canDelete(_ profile: ModelProfile) -> Bool {
        switch readiness[profile.id] ?? .absent {
        case .ready, .corrupt, .incompatible: return true
        default: return false
        }
    }

    private func refresh() async {
        var states: [String: ModelReadiness] = [:]
        for profile in profiles { states[profile.id] = await services.models.readiness(profile) }
        readiness = states
    }

    private func requestDownload(_ profile: ModelProfile) {
        guard activeModelID == nil else { return }
        if readiness[profile.id] == .ready {
            performVerification(profile)
            return
        }
        operation = Task { @MainActor in
            do {
                let capacity = try await services.models.storageCapacity(for: [profile])
                guard capacity.hasEnoughSpace else {
                    message = "Not enough storage. Free exactly \(formattedBytes(capacity.shortageBytes)); \(formattedBytes(capacity.availableBytes)) is currently available."
                    return
                }
                switch DownloadAccessPolicy.decision(for: profile.downloadBytes, connectivity: connectivity.snapshot) {
                case .offline:
                    message = "Connect to the internet, then tap Retry. Partial downloads are saved."
                case .confirmCellular:
                    pendingCellularDownload = profile
                case .allow:
                    performDownload(profile)
                }
            } catch { message = error.localizedDescription }
        }
    }

    private func performVerification(_ profile: ModelProfile) {
        operation = Task { @MainActor in
            message = "Verifying \(modelTitle(profile))…"
            await refresh()
            message = readiness[profile.id] == .ready ? "Model verified and ready." : "This model needs repair."
        }
    }

    private func performDownload(_ profile: ModelProfile) {
        guard activeModelID == nil else { return }
        activeModelID = profile.id
        message = ""
        // A download keeps the screen awake; the hold ends when the download ends or is cancelled.
        let wakeHold = ScreenWakeLock.shared.hold()
        operation = Task { @MainActor in
            defer { activeModelID = nil; wakeHold.release() }
            do {
                switch readiness[profile.id] ?? .absent {
                case .corrupt, .incompatible:
                    try await services.models.repair(profile) { value in
                        Task { @MainActor in progressByModel[profile.id] = max(progressByModel[profile.id] ?? 0, value) }
                    }
                default:
                    try await services.models.install(profile) { value in
                        Task { @MainActor in progressByModel[profile.id] = max(progressByModel[profile.id] ?? 0, value) }
                    }
                }
                message = "Model verified and ready."
            } catch is CancellationError {
                message = "Paused. Verified download chunks are saved; tap Resume while Manent is open."
            } catch {
                message = connectivity.snapshot.kind == .offline
                    ? "Connect to the internet, then tap Retry. Partial downloads are saved."
                    : error.localizedDescription
            }
            await refresh()
        }
    }

    private func delete(_ profile: ModelProfile) {
        operation = Task { @MainActor in
            do {
                try await services.models.remove(profile)
                progressByModel[profile.id] = nil
                message = "Model deleted. Existing meetings kept their audio, transcripts, and minutes."
            } catch { message = error.localizedDescription }
            await refresh()
        }
    }
}

#Preview {
    NavigationStack {
        SettingsView()
            .environment(SettingsViewModel())
            .modelContainer(for: Meeting.self, inMemory: true)
    }
}
