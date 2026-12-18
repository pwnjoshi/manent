import SwiftUI
import SwiftData

/// Pick the voice this one belongs to.
@MainActor
struct MeetingVoiceMergeScreen: View {
    let meeting: Meeting
    let row: MeetingVoiceRow
    let onDone: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.appEnvironment) private var services
    private var store: MeetingRecordStore { services.records }
    @State private var selection: String?
    @State private var errorMessage: String?

    /// Other voices: unnamed ones and people who spoke.
    private var targets: [MeetingVoiceRow] {
        let record = store.record(for: meeting.id)
        var rows = MeetingPeopleEditor.voices(in: meeting, record: record).filter { $0.id != row.id }
        for person in meeting.namedAttendees where person.id != row.assignedPersonID {
            guard !rows.contains(where: { $0.assignedPersonID == person.id }),
                  let voice = MeetingPeopleEditor.voiceRow(for: person, in: meeting, record: record) else { continue }
            rows.append(voice)
        }
        return rows.sorted {
            MeetingVoiceSamples.stats(for: $0, in: meeting).talkTime > MeetingVoiceSamples.stats(for: $1, in: meeting).talkTime
        }
    }

    var body: some View {
        let targets = self.targets
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Pick the voice \(row.label) belongs to. Use this when one person was split into two, for example after moving to the phone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                PeopleSectionTitle(text: "Voices")
                PeopleCard {
                    if targets.isEmpty {
                        Text("There is no other voice in this meeting.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .padding(.horizontal, 16)
                    }
                    ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                        if index > 0 { PeopleRowDivider() }
                        Button { selection = target.id } label: { targetRow(target) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selection == target.id ? .isSelected : [])
                    }
                }
                if let chosen = targets.first(where: { $0.id == selection }) {
                    Text("Merging moves all \(row.segmentIDs.count == 1 ? "1 line" : "\(row.segmentIDs.count) lines") to \(name(of: chosen)). You can split them again later.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Merge \(row.label)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                PrepConfirmButton(isEnabled: selection != nil) { merge(into: targets) }
            }
        }
        .recordErrorAlert("Could Not Merge", message: $errorMessage)
    }

    private func name(of target: MeetingVoiceRow) -> String {
        meeting.participants.first { $0.id == target.assignedPersonID }?.name ?? target.label
    }

    private func targetRow(_ target: MeetingVoiceRow) -> some View {
        let person = meeting.participants.first { $0.id == target.assignedPersonID }
        let stats = MeetingVoiceSamples.stats(for: target, in: meeting)
        return HStack(spacing: 12) {
            MeetingPersonRow(initials: person?.initials ?? "?", colorHex: person?.avatarColorHex ?? "#8E8E93",
                             name: person?.name ?? target.label, detail: stats.talkTimeText, showsChevron: false)
            Image(systemName: selection == target.id ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(selection == target.id ? Theme.Colors.manentAccent : Color.secondary)
                .padding(.trailing, 16)
                .accessibilityHidden(true)
        }
    }

    private func merge(into targets: [MeetingVoiceRow]) {
        guard let target = targets.first(where: { $0.id == selection }) else { return }
        do {
            try MeetingPeopleEditor.merge(row, into: target, meeting: meeting, context: context, store: store)
            MeetingPeopleEditor.logChange("\(row.label) merged into \(name(of: target))", meeting: meeting, store: store)
            onDone()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
