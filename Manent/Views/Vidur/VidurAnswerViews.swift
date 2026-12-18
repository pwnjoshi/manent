import SwiftUI
import UIKit
import OfflineEngineKit

// Vidur's conversation and answers, as a calm chat: the user's words in an accent bubble on the right,
// Vidur's answer on the left as plain text (inside a card only when it has sources), native rows for lists and
// actions, source chips that open the meeting, and follow-up chips.

/// Everything one answer needs to draw itself.
struct VidurAnswerCardModel {
    var text: String
    var citations: [VidurCitation]
    var people: [String]
    var tasks: [VidurQuickTask]
    var suggestions: [String]
    var notice: String?
    var isRefining: Bool
    var currentMeetingID: UUID?
    /// True while the model is writing the reply, so the words on screen are still growing.
    var isWriting = false
    var completedTaskKeys: Set<String> = []
    /// Other ways to find it, shown under an answer that found nothing.
    var tryInstead: [VidurTryInstead] = []
}

/// A suggestion under "Try instead" when Vidur could not find an answer.
struct VidurTryInstead: Identifiable, Equatable {
    /// What tapping the suggestion does.
    enum Action: Equatable {
        /// Open Search with this text.
        case search(String)
        /// Ask Vidur this question.
        case ask(String)
    }

    let title: String
    let detail: String
    let action: Action
    var id: String { title }

    /// Suggestions for a question Vidur could not answer: search the transcripts for its key words,
    /// and ask about the meeting's series when there is one.
    static func make(for prompt: String, seriesName: String?) -> [VidurTryInstead] {
        var result: [VidurTryInstead] = []
        if let term = keyTerm(in: prompt) {
            result.append(VidurTryInstead(title: "Search transcripts for \u{201C}\(term)\u{201D}",
                                          detail: "Finds exact words, even in passing", action: .search(term)))
        }
        if let seriesName, !seriesName.isEmpty {
            result.append(VidurTryInstead(title: "Ask about the \(seriesName) series",
                                          detail: "Vidur knows these meetings",
                                          action: .ask("What did the \(seriesName) series decide?")))
        }
        return result
    }

    /// The most specific word in a question: a capitalised word that does not start the sentence,
    /// otherwise the longest word that is not a common question word.
    static func keyTerm(in prompt: String) -> String? {
        let common: Set<String> = ["what", "when", "where", "which", "who", "whom", "whose", "why", "how", "did",
                                   "does", "do", "we", "the", "a", "an", "about", "decide", "decided", "say",
                                   "said", "is", "are", "was", "were", "for", "of", "in", "on", "to", "and",
                                   "our", "my", "you", "i", "it", "that", "this", "with", "any", "there"]
        let words = prompt.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if let proper = words.dropFirst().first(where: { $0.first?.isUppercase == true && !common.contains($0.lowercased()) }) {
            return proper
        }
        return words.filter { $0.count > 3 && !common.contains($0.lowercased()) }.max { $0.count < $1.count }
    }
}

/// Vidur's side of one exchange.
struct VidurAssistantMessage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let prompt: String
    let model: VidurAnswerCardModel
    let showsSources: Bool
    let now: Date
    let onOpenSource: (VidurCitation) -> Void
    let onOpenTask: (VidurQuickTask) -> Void
    let onToggleTask: (VidurQuickTask) -> Void
    let onAsk: (String) -> Void
    /// Runs a "Try instead" suggestion. Searches are passed to the Search tab by the caller.
    var onTryInstead: (VidurTryInstead.Action) -> Void = { _ in }

    private var hasSources: Bool { showsSources && !model.citations.isEmpty }

    private func chipTitle(_ citation: VidurCitation) -> String {
        var title = citation.meetingTitle
        if title.count > 22 { title = String(title.prefix(21)) + "\u{2026}" }
        if citation.hasTimestamp { title += " \u{00B7} \(citation.timecode)" }
        else if let label = citation.sourceLabel { title += " \u{00B7} \(label)" }
        return title
    }

    private var rowSymbol: String {
        let label = model.citations.first?.sourceLabel
        if label == "Decision" { return "checkmark.seal" }
        if label == "Open issue" { return "questionmark.circle" }
        return "circle.fill"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.text.isEmpty {
                VidurTypingIndicator()
            } else {
                answerBody
            }
            if !model.suggestions.isEmpty {
                VidurFollowUpChips(questions: model.suggestions, onAsk: onAsk)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.text.count)
        .contextMenu {
            if !model.text.isEmpty {
                Button {
                    UIPasteboard.general.string = model.text
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                Button {
                    onAsk(prompt)
                } label: {
                    Label("Ask again", systemImage: "arrow.clockwise")
                }
            }
        }
    }

    @ViewBuilder
    private var answerBody: some View {
        let layout = VidurAnswerLayout.parse(model.text)
        let showsRows = !layout.bullets.isEmpty && model.tasks.isEmpty
        VStack(alignment: .leading, spacing: 12) {
            if !layout.intro.isEmpty {
                Text(layout.intro)
                    .font(.body)
                    .lineSpacing(3)
                    .contentTransition(.identity)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Vidur says: " + layout.intro)
            }
            if showsRows {
                resultRows(layout.bullets)
            } else if !model.tasks.isEmpty {
                taskRows(extra: max(0, layout.bullets.count - model.tasks.count))
            }
            if showsRows, !layout.outro.isEmpty {
                Text(layout.outro).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.isRefining {
                VidurTypingIndicator(
                    label: model.isWriting ? "Writing from your meetings\u{2026}" : "Checking the transcript in more depth\u{2026}",
                    font: .footnote)
            }
            if hasSources { sources }
            if hasSources, !model.people.isEmpty { people }
            if !model.tryInstead.isEmpty, !model.isRefining { tryInsteadRows }
            if let notice = model.notice, !model.isRefining {
                Label(notice, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(hasSources ? 16 : 0)
        .background {
            if hasSources {
                RoundedRectangle(cornerRadius: Spacing.Radius.card, style: .continuous).fill(VidurStyle.surface)
            }
        }
    }

    // MARK: Parts

    private var tryInsteadRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            VidurSectionLabel(title: "Try instead")
            VStack(spacing: 0) {
                ForEach(Array(model.tryInstead.enumerated()), id: \.element.id) { index, suggestion in
                    if index > 0 { Divider().padding(.leading, 44) }
                    Button { onTryInstead(suggestion.action) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(VidurStyle.accent)
                                .frame(width: 20)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(suggestion.title).font(.subheadline).foregroundStyle(.primary)
                                Text(suggestion.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(RoundedRectangle(cornerRadius: Spacing.Radius.cardCompact, style: .continuous).fill(VidurStyle.surface))
        }
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 6) {
            VidurSectionLabel(title: "Sources")
            VidurFlowLayout(spacing: 8) {
                ForEach(model.citations) { citation in
                    Button { onOpenSource(citation) } label: {
                        Label(chipTitle(citation), systemImage: citation.hasTimestamp ? "waveform" : "doc.text")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(VidurStyle.accent)
                            .lineLimit(1)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(VidurStyle.accent.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Source: \(citation.meetingTitle)" + (citation.hasTimestamp ? " at \(citation.timecode)" : ""))
                    .accessibilityHint(citation.hasTimestamp ? "Plays the recording at this moment" : "Opens the meeting")
                }
            }
        }
    }

    private var people: some View {
        HStack(spacing: 14) {
            ForEach(Array(model.people.prefix(3).enumerated()), id: \.offset) { offset, name in
                HStack(spacing: 6) {
                    VidurAvatar(name: name, colorIndex: offset)
                    Text(name.split(separator: " ").first.map(String.init) ?? name).font(.subheadline)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// A list of decisions or open issues, one native row each.
    private func resultRows(_ bullets: [String]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(bullets.enumerated()), id: \.offset) { offset, line in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: rowSymbol)
                        .font(rowSymbol == "circle.fill" ? Font.system(size: 6) : Font.body)
                        .foregroundStyle(VidurStyle.accent)
                        .frame(width: 22, height: 22)
                        .accessibilityHidden(true)
                    Text(line)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 11)
                .accessibilityElement(children: .combine)
                if offset < bullets.count - 1 { Divider().padding(.leading, 48) }
            }
        }
        .background(VidurStyle.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func detail(_ task: VidurQuickTask) -> (text: String, overdue: Bool) {
        var parts: [String] = []
        if let owner = task.owner, !owner.isEmpty { parts.append(owner.split(separator: " ").first.map(String.init) ?? owner) }
        var overdue = false
        if let due = task.dueDate {
            parts.append("due " + due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
            overdue = !task.isCompleted && due < now
        } else if let text = task.dueText, !text.isEmpty {
            parts.append("due \(text)")
        }
        return (parts.joined(separator: " \u{00B7} "), overdue)
    }

    /// Actions with owner and due date. The circle marks one done after a confirmation.
    private func taskRows(extra: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(model.tasks.enumerated()), id: \.offset) { offset, task in
                let info = detail(task)
                let done = task.isCompleted || model.completedTaskKeys.contains(VidurTaskKey.key(for: task))
                HStack(spacing: 4) {
                    Button { onToggleTask(task) } label: {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(done ? Color.green : (info.overdue ? VidurStyle.overdue : VidurStyle.pending))
                            .frame(width: 40, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(done)
                    .accessibilityLabel(done ? "Done: \(task.title)" : "Mark \(task.title) as done")
                    .accessibilityHint(done ? "" : "Asks you to confirm first")
                    Button { onOpenTask(task) } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.title)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .strikethrough(done)
                                    .multilineTextAlignment(.leading)
                                if !info.text.isEmpty {
                                    Text(info.text)
                                        .font(.footnote)
                                        .foregroundStyle(info.overdue && !done ? VidurStyle.overdue : VidurStyle.secondaryText)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the meeting")
                }
                .padding(.leading, 6).padding(.trailing, 14)
                if offset < model.tasks.count - 1 { Divider().padding(.leading, 50) }
            }
            if extra > 0 {
                Divider().padding(.leading, 50)
                Text("and \(extra) more in your meetings")
                    .font(.footnote)
                    .foregroundStyle(VidurStyle.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
        .background(VidurStyle.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
