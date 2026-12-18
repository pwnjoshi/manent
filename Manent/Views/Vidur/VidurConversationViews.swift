import SwiftUI
import OfflineEngineKit

/// Tappable follow-up questions under an answer.
struct VidurFollowUpChips: View {
    let questions: [String]
    let onAsk: (String) -> Void

    var body: some View {
        VidurFlowLayout(spacing: 8) {
            ForEach(questions, id: \.self) { question in
                Button { onAsk(question) } label: {
                    Text(question)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(VidurStyle.accent)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(VidurStyle.accent.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Asks Vidur this question")
            }
        }
    }
}

/// One question and its answer.
struct VidurConversationRow: View {
    let prompt: String
    let model: VidurAnswerCardModel
    let showsSources: Bool
    let now: Date
    let onOpenSource: (VidurCitation) -> Void
    let onOpenTask: (VidurQuickTask) -> Void
    let onToggleTask: (VidurQuickTask) -> Void
    let onAsk: (String) -> Void
    var onTryInstead: (VidurTryInstead.Action) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VidurPromptBubble(text: prompt)
            VidurAssistantMessage(prompt: prompt, model: model, showsSources: showsSources, now: now,
                                  onOpenSource: onOpenSource, onOpenTask: onOpenTask,
                                  onToggleTask: onToggleTask, onAsk: onAsk, onTryInstead: onTryInstead)
        }
    }
}

/// Vidur's start screen: a greeting by name, one line about what needs attention, smart suggestions and
/// recent questions.
struct VidurEmptyState: View {
    /// A recent question and when it was asked, as display text.
    struct Recent: Identifiable {
        let id = UUID()
        let question: String
        let when: String
    }

    let title: String
    let insight: String?
    let detail: String
    let suggestions: [VidurSmartSuggestion]
    let recent: [Recent]
    let onAsk: (String) -> Void

    private func row(icon: String, tint: Color, title: String, detail: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary).multilineTextAlignment(.leading)
                if let detail { Text(detail).font(.footnote).foregroundStyle(VidurStyle.secondaryText) }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    VidurSectionLabel(title: "Suggested").padding(.leading, 16)
                    VStack(spacing: 0) {
                        ForEach(Array(suggestions.enumerated()), id: \.offset) { offset, suggestion in
                            Button { onAsk(suggestion.text) } label: {
                                row(icon: suggestion.symbol, tint: VidurStyle.accent, title: suggestion.text, detail: nil)
                            }
                            .buttonStyle(.plain)
                            if offset < suggestions.count - 1 { Divider().padding(.leading, 52) }
                        }
                    }
                    .background(VidurStyle.surface, in: RoundedRectangle(cornerRadius: Spacing.Radius.xl, style: .continuous))
                }
            }
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    VidurSectionLabel(title: "Recent").padding(.leading, 16)
                    VStack(spacing: 0) {
                        ForEach(Array(recent.enumerated()), id: \.offset) { offset, item in
                            Button { onAsk(item.question) } label: {
                                row(icon: "clock", tint: VidurStyle.secondaryText, title: item.question, detail: item.when)
                            }
                            .buttonStyle(.plain)
                            if offset < recent.count - 1 { Divider().padding(.leading, 52) }
                        }
                    }
                    .background(VidurStyle.surface, in: RoundedRectangle(cornerRadius: Spacing.Radius.xl, style: .continuous))
                }
            }
            Text("Vidur runs on this iPhone and uses a small on-device model. It relies on your saved minutes and transcripts, and tells you when it can\u{2019}t find something. Your meetings never leave your phone.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sparkles")
                .font(.body)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(VidurStyle.accent, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if let insight {
                    Text(insight)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(VidurStyle.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [VidurStyle.accent.opacity(0.14), Color.cyan.opacity(0.12)],
                startPoint: .leading, endPoint: .trailing),
            in: RoundedRectangle(cornerRadius: Spacing.Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
