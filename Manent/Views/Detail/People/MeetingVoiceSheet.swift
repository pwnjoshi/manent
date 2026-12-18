import SwiftUI
import SwiftData

/// One detected voice.
///
/// Listen to its clips, say who it is (with a confirmation before assigning), or fix it: merge it with
/// another voice, split it into two people, take it out of the meeting or keep it unknown.
@MainActor
struct MeetingVoiceSheet: View {
    let meeting: Meeting
    let row: MeetingVoiceRow
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appEnvironment) private var services
    private var store: MeetingRecordStore { services.records }
    @State private var player = VoiceSamplePlayer()
    @State private var pendingAssignee: Speaker?
    @State private var confirmsRemoval = false
    @State private var showsNewPerson = false
    /// The name "Someone new" opens with: empty, or the suggested name.
    @State private var newPersonName = ""
    @State private var errorMessage: String?

    private var samples: [MeetingVoiceSample] { MeetingVoiceSamples.samples(for: row, in: meeting) }

    /// Named attendees other than the one this voice already belongs to.
    private var people: [Speaker] {
        meeting.namedAttendees.filter { $0.id != row.assignedPersonID }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    listenSection
                    whoSection
                    fixSection
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(row.label).font(.headline)
                        Text(voiceSummary(row, in: meeting)).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                ToolbarItem(placement: .cancellationAction) {
                    PrepCloseButton { close() }
                }
            }
            .navigationDestination(for: Fix.self) { fix in
                switch fix {
                case .merge: MeetingVoiceMergeScreen(meeting: meeting, row: row) { close() }
                case .split: MeetingVoiceSplitScreen(meeting: meeting, row: row) { close() }
                }
            }
            .sheet(isPresented: $showsNewPerson) {
                MeetingNewPersonSheet(meeting: meeting, voice: row, suggestedName: newPersonName) { close() }
            }
            .alert(assignTitle, isPresented: Binding(get: { pendingAssignee != nil },
                                                     set: { if !$0 { pendingAssignee = nil } })) {
                Button("Assign") { assign(includeWork: true) }
                Button("Assign Lines Only") { assign(includeWork: false) }
                Button("Cancel", role: .cancel) { pendingAssignee = nil }
            } message: {
                Text(assignMessage)
            }
            .alert("Not Part of the Meeting?", isPresented: $confirmsRemoval) {
                Button("Remove Lines", role: .destructive) { removeVoice() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("\(row.label)\u{2019}s \(lineCountText) are removed from the transcript. The recording itself is kept.")
            }
            .recordErrorAlert("Could Not Update People", message: $errorMessage)
            .onDisappear { player.stop() }
        }
        .tint(Theme.Colors.manentAccent)
    }

    /// Navigation value for the merge and split screens under "Fix this voice".
    private enum Fix: Hashable { case merge, split }

    private var lineCountText: String {
        row.segmentIDs.count == 1 ? "1 line" : "\(row.segmentIDs.count) lines"
    }

    // MARK: Sections

    @ViewBuilder
    private var listenSection: some View {
        PeopleSectionTitle(text: "Listen")
        PeopleCard {
            if samples.isEmpty {
                Text("No clear clip of this voice to play.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .padding(.horizontal, 16)
            }
            ForEach(Array(samples.enumerated()), id: \.element.id) { index, sample in
                if index > 0 { PeopleRowDivider(leading: 60) }
                PeopleClipRow(sample: sample, canPlay: meeting.resolvedAudioFileURL != nil,
                              isPlaying: player.isPlaying(sample)) {
                    guard let url = meeting.resolvedAudioFileURL else { return }
                    player.toggle(sample, audioURL: url)
                }
            }
        }
    }

    /// Who was addressed by name right before this voice spoke, offered for a voice nobody has named yet.
    private var suggestion: String? {
        row.assignedPersonID == nil ? MeetingVoiceChecks.suggestedName(for: row, in: meeting) : nil
    }

    @ViewBuilder
    private var suggestionRow: some View {
        if let name = suggestion {
            let existing = meeting.namedAttendees.first { person in
                person.id != row.assignedPersonID
                    && MeetingRecordFormatting.firstName(person.name).lowercased() == name.lowercased()
            }
            Button {
                if let existing {
                    pendingAssignee = existing
                } else {
                    newPersonName = name
                    showsNewPerson = true
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Color.orange, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Suggested: \(existing?.name ?? name)").font(.body).foregroundStyle(.primary)
                        Text("Addressed by name just before this voice spoke").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(existing == nil ? "Adds \(name) to the meeting with this voice" : "Assigns this voice to \(name)")
            PeopleRowDivider()
        }
    }

    @ViewBuilder
    private var whoSection: some View {
        PeopleSectionTitle(text: "Who is this?")
        PeopleCard {
            suggestionRow
            Button {
                newPersonName = ""
                showsNewPerson = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "plus")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Theme.Colors.manentAccent, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Someone new\u{2026}").font(.body).foregroundStyle(.primary)
                        Text("Add as a guest, e.g. a vendor on the phone").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            let record = store.record(for: meeting.id)
            ForEach(people, id: \.id) { person in
                PeopleRowDivider()
                Button { pendingAssignee = person } label: {
                    MeetingPersonRow(initials: person.initials, colorHex: person.avatarColorHex, name: person.name,
                                     detail: MeetingPeopleDirectory.roleTitle(for: person, chairID: nil) + " \u{00B7} "
                                        + MeetingAttendanceBook.status(of: person, in: meeting, record: record,
                                                                                    sidecars: services.momSidecars, studio: services.minutesStudio).label)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Assigns this voice to \(person.name)")
            }
        }
    }

    @ViewBuilder
    private var fixSection: some View {
        PeopleSectionTitle(text: "Fix this voice")
        PeopleCard {
            NavigationLink(value: Fix.merge) {
                PeopleActionLabel(title: "Merge With Another Voice")
            }
            .buttonStyle(.plain)
            PeopleRowDivider(leading: 16)
            NavigationLink(value: Fix.split) {
                PeopleActionLabel(title: "Split Into Two People")
            }
            .buttonStyle(.plain)
            .disabled(row.segmentIDs.count < 2)
            PeopleRowDivider(leading: 16)
            PeopleActionRow(title: "Not Part of the Meeting", role: .destructive) { confirmsRemoval = true }
            if row.assignedPersonID != nil {
                PeopleRowDivider(leading: 16)
                PeopleActionRow(title: "Keep as Unknown") {
                    run { try MeetingPeopleEditor.keepUnknown(row, meeting: meeting, context: context, store: store) }
                }
            }
        }
    }

    // MARK: Assign

    private var assignTitle: String {
        guard let person = pendingAssignee else { return "" }
        return "Assign \(row.label) to \(person.name)?"
    }

    private var assignMessage: String {
        guard let person = pendingAssignee else { return "" }
        let effects = MeetingPeopleEditor.assignmentEffects(of: row, to: person, in: meeting)
        let first = MeetingRecordFormatting.firstName(person.name)
        return "These will show \(first):\n" + effects.map { "\u{2022} \($0)" }.joined(separator: "\n")
    }

    private func assign(includeWork: Bool) {
        guard let person = pendingAssignee else { return }
        pendingAssignee = nil
        run {
            try MeetingPeopleEditor.assign(row, to: person, meeting: meeting, context: context,
                                           store: store, includeWork: includeWork)
            MeetingPeopleEditor.logChange("\(row.label) is now \(person.name)", meeting: meeting, store: store)
            close()
        }
    }

    private func removeVoice() {
        run {
            try MeetingPeopleEditor.removeVoice(row, meeting: meeting, context: context, store: store)
            close()
        }
    }

    private func close() {
        player.stop()
        dismiss()
    }

    private func run(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}

/// Label of a pushed fix row: title and chevron.
struct PeopleActionLabel: View {
    let title: String

    var body: some View {
        HStack {
            Text(title).font(.body).foregroundStyle(.primary)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}
