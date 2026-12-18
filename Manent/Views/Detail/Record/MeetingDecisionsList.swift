import SwiftUI
import OfflineEngineKit

/// "Decisions" segment: one row per decision with the resolution, a status chip and who decided it and when.
/// Rows read `MeetingMinutesContent`, so they match the Minutes tab and the exports.
@MainActor
struct MeetingDecisionsList: View {
    let viewModel: MeetingDetailViewModel
    @Environment(\.modelContext) private var context
    @Environment(\.appEnvironment) private var services
    private var store: MeetingRecordStore { services.records }
    @State private var composing = false

    var body: some View {
        let content = viewModel.minutesContent
        let decisions = content?.decisions ?? []
        let hasMinutes = viewModel.summary != nil
        let analysis = viewModel.meeting?.offlineAnalysis
        VStack(alignment: .leading, spacing: 12) {
            // Decisions: a title-3 header with the count, one card per decision, then
            // Add Decision as its own card.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Decisions")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if !decisions.isEmpty {
                    Text("\(decisions.count)").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            if decisions.isEmpty {
                Text("No decisions were recorded.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .recordCard()
            }
            ForEach(decisions) { decision in
                row(decision, analysis: analysis)
                    .recordCardBackground()
            }
            addButton(enabled: hasMinutes)
                .recordCardBackground()
            if !hasMinutes {
                Text("Decisions can be added once the minutes are ready.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .sheet(isPresented: $composing) {
            if let meeting = viewModel.meeting {
                MeetingDecisionEditSheet(
                    title: "New Decision",
                    people: MeetingPeopleEditor.ownerChoices(for: meeting),
                    initialText: "",
                    initialDecider: nil,
                    onSave: { text, decider in
                        try MeetingRecordEditor.addDecision(text, decidedBy: decider, meeting: meeting,
                                                            context: context, store: store)
                    },
                    onDelete: nil
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
    }

    private func addButton(enabled: Bool) -> some View {
        Button {
            composing = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.title3.weight(.medium))
                    .accessibilityHidden(true)
                Text("Add Decision")
                    .font(.body.weight(.medium))
            }
            .foregroundStyle(enabled ? Theme.Colors.manentAccent : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func decidedLine(_ decision: MeetingMinutesContent.Decision, time: TimeInterval?) -> String? {
        if let name = decision.decidedBy, let time {
            return "Decided by \(name) \u{00B7} \(MeetingEvidence.clock(time))"
        }
        if let name = decision.decidedBy { return "Decided by \(name)" }
        if let time { return "At \(MeetingEvidence.clock(time)) in the recording" }
        return nil
    }

    private func row(_ decision: MeetingMinutesContent.Decision, analysis: MeetingAnalysisCheckpoint?) -> some View {
        let status = MeetingEvidence.status(of: decision.text, in: analysis)
        let time = MeetingEvidence.firstTime(of: MeetingEvidence.decision(decision.text, in: analysis), in: analysis)
        let line = decidedLine(decision, time: time)
        return NavigationLink {
            MeetingDecisionDetail(viewModel: viewModel, index: decision.index)
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(decision.text)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineSpacing(2)
                    RecordChip(title: status.title, tint: status.tint)
                    if let line {
                        Text(line).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the decision")
    }
}
