import AVFoundation
import SwiftUI

/// Asks how people will be told they are being recorded, before recording starts
/// ("Recording notice"). Manent can say a short notice aloud, or the person can tell everyone.
@MainActor
struct RecordingNoticeSheet: View {
    let meetingTitle: String
    /// Called with true when Manent should play the spoken notice before recording.
    let onStart: (_ playNotice: Bool) -> Void
    let onCancel: () -> Void
    @State private var playsNotice = true
    @State private var dontAskAgain = false

    /// The exact words spoken by `RecordingNoticeSpeaker`.
    static let noticeText = "This meeting is being recorded and transcribed on this iPhone."

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Image(systemName: "mic.fill")
                        .font(.largeTitle)
                        .foregroundStyle(Theme.Colors.manentAccent)
                        .accessibilityHidden(true)
                    Text("Let Everyone Know")
                        .font(.title3.bold())
                    Text("People should know they\u{2019}re being recorded. Manent can say it for you, or you can tell them yourself.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                    PeopleCard {
                        choiceRow("Play a Short Notice", detail: "\u{201C}\(Self.noticeText)\u{201D}", selected: playsNotice) {
                            playsNotice = true
                        }
                        PeopleRowDivider(leading: 16)
                        choiceRow("I\u{2019}ve Told Everyone", detail: "Nothing is played.", selected: !playsNotice) {
                            playsNotice = false
                        }
                        PeopleRowDivider(leading: 16)
                        Toggle("Don\u{2019}t Ask Again for \(meetingTitle)", isOn: $dontAskAgain)
                            .tint(.green)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 52)
                    }
                    .padding(.top, 4)
                    Button {
                        RecordingNoticePreferences.setSkip(dontAskAgain, forTitle: meetingTitle)
                        onStart(playsNotice)
                    } label: {
                        Text("Start Recording")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Theme.Colors.manentAccent)
                    .padding(.top, 8)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { PrepCloseButton { onCancel() } }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
    }

    private func choiceRow(_ title: String, detail: String, selected: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body).foregroundStyle(.primary)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.Colors.manentAccent)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Speaks the recording notice once and reports when it has finished, so recording starts after it.
@MainActor
final class RecordingNoticeSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var completion: (() -> Void)?

    func speak(_ text: String, then completion: @escaping () -> Void) {
        self.completion = completion
        synthesizer.delegate = self
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finish() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finish() }
    }

    private func finish() {
        let done = completion
        completion = nil
        done?()
    }
}
