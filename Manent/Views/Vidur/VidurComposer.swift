import SwiftUI
import OfflineEngineKit

/// The message field with a send button and the scope pill, inside one rounded container.
struct VidurComposer: View {
    @Binding var text: String
    @Binding var scope: VidurSearchScope
    let placeholder: String
    let canSend: Bool
    let showsScope: Bool
    let onSend: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                Image(systemName: "sparkle")
                    .foregroundStyle(VidurStyle.accent)
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
                TextField(placeholder, text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .padding(.vertical, 6)
                    .accessibilityLabel("Message Vidur")
                Button(action: onSend) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title)
                        .foregroundStyle(canSend ? VidurStyle.accent : VidurStyle.pending)
                }
                .disabled(!canSend)
                .accessibilityLabel("Send")
            }
            if showsScope {
                Menu {
                    Picker("Search in", selection: $scope) {
                        ForEach(VidurSearchScope.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "text.magnifyingglass").font(.caption)
                        Text(scope.pillTitle)
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(VidurStyle.accent)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(VidurStyle.accent.opacity(0.10), in: Capsule())
                }
                .accessibilityLabel("Searching in \(scope.pillTitle)")
                .accessibilityHint("Choose which meetings Vidur reads")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Spacing.Radius.cardLarge, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Spacing.Radius.cardLarge, style: .continuous).stroke(Color.primary.opacity(0.06)))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
}
