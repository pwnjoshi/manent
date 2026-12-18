import SwiftUI
import SwiftData
import OfflineEngineKit

/// "Decision detail": the decision, its status and reason, how it was decided (quotes you can play), who decided it
/// and where it came from.
@MainActor
struct MeetingDecisionDetail: View {
    let viewModel: MeetingDetailViewModel
    let index: Int
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appEnvironment) private var services
    private var store: MeetingRecordStore { services.records }
    @State private var editing = false
    @State private var saveError: String?
    @State private var playingTurnID: String?

    private var decision: String? {
        guard let summary = viewModel.summary, summary.keyDecisions.indices.contains(index) else { return nil }
        return summary.keyDecisions[index]
    }

    private func dayText(_ meeting: Meeting) -> String {
        (meeting.scheduledStartTime ?? meeting.createdAt).formatted(.dateTime.day().month(.abbreviated))
    }

    var body: some View {
        ScrollView {
            if let meeting = viewModel.meeting, let decision {
                let result = meeting.offlineAnalysis
                let evidence = MeetingEvidence.decision(decision, in: result)
                let status = MeetingEvidence.status(of: decision, in: result)
                let why = MeetingEvidence.why(for: evidence, text: decision, in: result)
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(meeting.title) \u{00B7} \(dayText(meeting)) \u{00B7} Decision")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(decision)
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    RecordChip(title: status.title, tint: status.tint)
                    if let why {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Why").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            Text(why).font(.body)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    evidenceSection(meeting: meeting, evidence: evidence, result: result)
                    deciderSection(meeting: meeting)
                    historySection(meeting: meeting)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            } else {
                ContentUnavailableView("Decision Unavailable", systemImage: "doc.text")
            }
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if decision != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { editing = true }
                        .foregroundStyle(Theme.Colors.manentAccent)
                }
            }
        }
        .sheet(isPresented: $editing) {
            if let decision, let meeting = viewModel.meeting {
                MeetingDecisionEditSheet(
                    title: "Edit Decision",
                    people: MeetingPeopleEditor.ownerChoices(for: meeting),
                    initialText: decision,
                    initialDecider: store.record(for: meeting.id).decider(at: index),
                    onSave: { text, decider in
                        try MeetingRecordEditor.updateDecision(at: index, text: text, decidedBy: decider,
                                                               meeting: meeting, context: context, store: store)
                    },
                    onDelete: {
                        try MeetingRecordEditor.deleteDecision(at: index, meeting: meeting, context: context, store: store)
                        editing = false
                        dismiss()
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .recordErrorAlert("Could Not Update Decision", message: $saveError)
        .onDisappear { viewModel.stopPlayback() }
    }

    @ViewBuilder
    private func evidenceSection(meeting: Meeting, evidence: [SourceEvidence],
                                 result: MeetingAnalysisCheckpoint?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("How It Was Decided")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .accessibilityAddTraits(.isHeader)
            let names = MeetingSpeakerNames(meeting: meeting, record: store.record(for: meeting.id))
            let moments: [EvidenceMoment] = result.map {
                MeetingEvidence.moments(from: evidence, result: $0, meeting: meeting, names: names)
            } ?? []
            if moments.isEmpty {
                Text("No supporting quotes were captured for this decision.")
                    .foregroundStyle(.secondary)
                    .recordCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(moments.enumerated()), id: \.offset) { entry in
                        EvidenceQuoteRow(
                            moment: entry.element,
                            canPlay: meeting.resolvedAudioFileURL != nil,
                            isPlaying: playingTurnID == entry.element.turnID && viewModel.isPlaying,
                            onTogglePlay: { RecordPlayback.toggle(entry.element, playing: &playingTurnID, viewModel: viewModel) }
                        )
                        if entry.offset < moments.count - 1 { Divider().padding(.leading, 16) }
                    }
                }
                .padding(.vertical, 4)
                .recordCardBackground()
            }
        }
    }

    private func deciderSection(meeting: Meeting) -> some View {
        let record = store.record(for: meeting.id)
        let currentID = record.decider(at: index)
        let people = meeting.namedAttendees
        let current = people.first(where: { $0.id == currentID })
        return VStack(alignment: .leading, spacing: 8) {
            Text("Decided By")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .accessibilityAddTraits(.isHeader)
            Menu {
                ForEach(people, id: \.id) { person in
                    Button {
                        setDecider(person.id, meeting: meeting)
                    } label: {
                        if person.id == currentID {
                            Label(person.name, systemImage: "checkmark")
                        } else {
                            Text(person.name)
                        }
                    }
                }
                if currentID != nil {
                    Divider()
                    Button("Clear", role: .destructive) { setDecider(nil, meeting: meeting) }
                }
            } label: {
                HStack {
                    Text(current?.name ?? "Not set").foregroundStyle(current == nil ? Color.secondary : Color.primary)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(minHeight: 28)
                .recordCard()
            }
            .disabled(people.isEmpty)
            .accessibilityLabel("Decided by")
            .accessibilityValue(current?.name ?? "Not set")
        }
    }

    private func historySection(meeting: Meeting) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("History")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 2) {
                Text("Recorded in the meeting")
                Text("\(dayText(meeting)) \u{00B7} from the transcript")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .recordCard()
            .accessibilityElement(children: .combine)
        }
    }

    private func setDecider(_ id: UUID?, meeting: Meeting) {
        do { try MeetingRecordEditor.setDecider(id, at: index, meeting: meeting, store: store) }
        catch { saveError = error.localizedDescription }
    }
}
/// New or edit decision sheet: text, decided-by picker and (when editing) Delete Decision.
/// Save and delete errors are shown in the sheet; the sheet closes only when the change was saved.
struct MeetingDecisionEditSheet: View {
    let title: String
    let people: [Speaker]
    let initialText: String
    let initialDecider: UUID?
    let onSave: (String, UUID?) throws -> Void
    let onDelete: (() throws -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var deciderID: UUID?
    @State private var confirmDelete = false
    @State private var errorMessage: String?

    init(title: String, people: [Speaker], initialText: String, initialDecider: UUID?,
         onSave: @escaping (String, UUID?) throws -> Void, onDelete: (() throws -> Void)?) {
        self.title = title
        self.people = people
        self.initialText = initialText
        self.initialDecider = initialDecider
        self.onSave = onSave
        self.onDelete = onDelete
        _text = State(initialValue: initialText)
        _deciderID = State(initialValue: initialDecider)
    }

    private var deciderName: String {
        people.first(where: { $0.id == deciderID })?.name ?? "Not set"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $text)
                            .scrollContentBackground(.hidden)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .accessibilityLabel("Decision")
                        if text.isEmpty {
                            Text("Decision").foregroundStyle(.tertiary)
                                .padding(.horizontal, 17).padding(.vertical, 16)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(height: 120)
                    .background(.background, in: RoundedRectangle(cornerRadius: Spacing.Radius.xl))
                    deciderRow
                    if onDelete != nil {
                        Button("Delete Decision", role: .destructive) { confirmDelete = true }
                            .frame(minHeight: 44)
                    }
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { save() }
                        .labelStyle(.iconOnly)
                        .toolbarConfirmButtonStyle()
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Delete this decision?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Decision", role: .destructive) { remove() }
                Button("Cancel", role: .cancel) {}
            }
            .recordErrorAlert("Could Not Save Decision", message: $errorMessage)
        }
    }

    private var deciderRow: some View {
        HStack {
            Text("Decided By")
            Spacer()
            Menu {
                Button("Not set") { deciderID = nil }
                ForEach(people, id: \.id) { person in
                    Button {
                        deciderID = person.id
                    } label: {
                        if person.id == deciderID {
                            Label(person.name, systemImage: "checkmark")
                        } else {
                            Text(person.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(deciderName).foregroundStyle(deciderID == nil ? Color.secondary : Color.primary)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
            }
            .disabled(people.isEmpty)
            .accessibilityLabel("Decided by")
            .accessibilityValue(deciderName)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .background(.background, in: RoundedRectangle(cornerRadius: Spacing.Radius.xl))
    }

    private func save() {
        do {
            try onSave(text, deciderID)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func remove() {
        do {
            try onDelete?()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
