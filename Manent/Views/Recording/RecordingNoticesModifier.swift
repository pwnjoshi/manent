import SwiftUI

/// The recording screen's notices when something goes wrong:
///
/// - banner across the top: paused for a call, microphone changed, no sound;
/// - decisions: battery at 10 %, storage almost full, very short recording.
///
/// Kept apart from `LiveRecordingView` so the screen's layout stays readable. The banner sits below
/// the top bar and never covers the recording controls.
@MainActor
struct RecordingNoticesModifier: ViewModifier {
    let viewModel: LiveRecordingViewModel
    let conditions: RecordingConditionsMonitor
    /// Stops and saves the recording, then writes the minutes.
    let onFinish: () -> Void
    /// Stops and saves the recording without writing minutes.
    let onKeepAsVoiceNote: () -> Void
    /// Deletes the recording and leaves the screen.
    let onDelete: () -> Void

    @State private var showsMicCheck = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                banner
                    .padding(.horizontal, 16)
                    .padding(.top, 62)
                    .animation(.snappy, value: bannerKey)
            }
            .onChange(of: viewModel.waveformLevels) { _, levels in
                conditions.observe(level: levels.first ?? 0,
                                   isCapturing: viewModel.isRecording && !viewModel.isPaused)
            }
            .onAppear { conditions.start() }
            .onDisappear { conditions.stop() }
            .alert(decisionTitle, isPresented: Binding(
                get: { conditions.decision != nil }, set: { if !$0 { conditions.decision = nil } }
            ), presenting: conditions.decision) { decision in
                switch decision {
                case .lowBattery:
                    Button("Keep Recording", role: .cancel) {}
                    Button("Finish Now") { onFinish() }
                case .lowStorage:
                    Button("Finish Recording") { onFinish() }
                    Button("Keep Recording", role: .cancel) {}
                }
            } message: { decision in
                switch decision {
                case .lowBattery:
                    Text("Recording continues and is saved every few seconds, so nothing is lost if iPhone turns off. Plug in to be safe.")
                case .lowStorage(let minutes):
                    Text("About \(minutes) minutes of recording space left. Finish now, or free up space in Settings and keep going.")
                }
            }
            .alert(viewModel.shortRecordingPrompt, isPresented: Bindable(viewModel).isShowingShortRecordingAlert) {
                Button("Keep as Voice Note") { onKeepAsVoiceNote() }
                Button("Delete Recording", role: .destructive) { onDelete() }
                Button("Keep Recording", role: .cancel) {}
            } message: {
                Text("Short recordings rarely make useful minutes. Keep it as a voice note, or delete it.")
            }
            .alert("Microphone", isPresented: $showsMicCheck) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Recording with \(conditions.currentInputName). Make sure nothing covers it and keep iPhone near the people speaking.")
            }
    }

    private var decisionTitle: String {
        switch conditions.decision {
        case .lowBattery(let percent): return "Battery at \(percent)%"
        case .lowStorage: return "iPhone Storage Almost Full"
        case nil: return ""
        }
    }

    /// Changes whenever a different banner shows, to animate the swap.
    private var bannerKey: String {
        if viewModel.recordingState == .interrupted { return "interrupted" }
        switch conditions.banner {
        case .microphoneChanged: return "mic"
        case .noSound: return "silence"
        case nil: return "none"
        }
    }

    @ViewBuilder
    private var banner: some View {
        if viewModel.recordingState == .interrupted {
            let onCall = conditions.isOnCall
            RecordingNoticeBanner(
                systemImage: onCall ? "phone.fill" : "pause.circle.fill",
                title: onCall ? "Paused for your call" : "Recording paused",
                message: viewModel.interruptionCanResume
                    ? "Nothing said while paused is recorded. Resume when you\u{2019}re back."
                    : "Nothing said while paused is recorded. Resume appears when the audio is free again.",
                buttonTitle: viewModel.interruptionCanResume ? "Resume" : nil
            ) { viewModel.resumeSession() }
        } else {
            switch conditions.banner {
            case .microphoneChanged(let previous, let current):
                RecordingNoticeBanner(
                    systemImage: previous.localizedCaseInsensitiveContains("airpods") ? "airpods" : "mic.fill",
                    title: "\(previous) disconnected",
                    message: "Now using the \(current). Keep iPhone near the people speaking.",
                    buttonTitle: "OK"
                ) { conditions.dismissBanner() }
            case .noSound:
                RecordingNoticeBanner(
                    systemImage: "mic.slash.fill",
                    title: "We can\u{2019}t hear anything",
                    message: "No sound for 30 seconds. Check the microphone or move closer.",
                    buttonTitle: "Check Mic"
                ) { showsMicCheck = true }
            case nil:
                EmptyView()
            }
        }
    }
}

/// Dark rounded notice with an icon, two lines of text and an optional white capsule button.
struct RecordingNoticeBanner: View {
    let systemImage: String
    let title: String
    let message: String
    let buttonTitle: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let buttonTitle {
                Button(action: action) {
                    Text(buttonTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.white, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(hex: "#1C1C1E").opacity(0.96), in: RoundedRectangle(cornerRadius: Spacing.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
