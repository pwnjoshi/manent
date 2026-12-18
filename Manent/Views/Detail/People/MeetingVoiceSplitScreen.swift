import SwiftUI
import SwiftData

/// Tick the lines said by someone else and choose who.
@MainActor
struct MeetingVoiceSplitScreen: View {
    let meeting: Meeting
    let row: MeetingVoiceRow
    /// A person to offer as the owner of the ticked lines even if they are not in the meeting yet (the name the
    /// meeting addressed). Choosing it adds them, reusing someone with that name from other meetings.
    var suggestedName: String? = nil
    /// Lines ticked when the screen opens.
    var initiallyTicked: [UUID] = []
    let onDone: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.appEnvironment) private var services
    private var store: MeetingRecordStore { services.records }
    @State private var player = VoiceSamplePlayer()
    @State private var ticked = Set<UUID>()
    @State private var owner: Speaker?
    /// True when the ticked lines go to `suggestedName`, who is added to the meeting on Move.
    @State private var ownerIsSuggested = false
    @State private var errorMessage: String?

    /// The attendee already called `suggestedName`, if any.
    private var suggestedAttendee: Speaker? {
        guard let suggestedName else { return nil }
        return meeting.namedAttendees.first {
            MeetingRecordFormatting.firstName($0.name).lowercased() == suggestedName.lowercased()
        }
    }

    /// Every line of the voice, as playable clips.
    private var lines: [MeetingVoiceSample] {
        let ids = Set(row.segmentIDs)
        return meeting.orderedTranscriptSegments.filter { ids.contains($0.id) }.map {
            MeetingVoiceSample(id: $0.id, startTime: $0.startTime, endTime: $0.endTime, text: $0.text)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(suggestedName.map { "The ticked lines followed a question to \($0). Listen, untick any that are not "
                                          + "theirs, and move the rest." }
                     ?? "Tick the lines said by a second person. Use this when two people were heard as one voice.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                PeopleSectionTitle(text: "Lines")
                PeopleCard {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                        if index > 0 { PeopleRowDivider() }
                        HStack(spacing: 0) {
                            PeopleClipRow(sample: line, canPlay: meeting.resolvedAudioFileURL != nil,
                                          isPlaying: player.isPlaying(line)) {
                                guard let url = meeting.resolvedAudioFileURL else { return }
                                player.toggle(line, audioURL: url)
                            }
                            Button { toggle(line.id) } label: {
                                Image(systemName: ticked.contains(line.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(ticked.contains(line.id) ? Theme.Colors.manentAccent : Color.secondary)
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless)
                            .padding(.trailing, 8)
                            .accessibilityLabel(ticked.contains(line.id) ? "Ticked" : "Not ticked")
                        }
                    }
                }
                PeopleCard {
                    HStack {
                        Text("Ticked lines belong to").font(.body)
                        Spacer(minLength: 8)
                        Menu {
                            if let suggestedName, suggestedAttendee == nil {
                                Button("\(suggestedName) (new)", systemImage: "person.badge.plus") {
                                    owner = nil
                                    ownerIsSuggested = true
                                }
                            }
                            ForEach(meeting.namedAttendees.filter { $0.id != row.assignedPersonID }, id: \.id) { person in
                                Button(person.name) {
                                    owner = person
                                    ownerIsSuggested = false
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(owner?.name ?? (ownerIsSuggested ? suggestedName : nil) ?? "Choose")
                                Image(systemName: "chevron.up.chevron.down").font(.footnote)
                            }
                            .foregroundStyle(.secondary)
                            .frame(minHeight: 44)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(suggestedName.map { "Lines for \($0)" } ?? "Split \(row.label)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                PrepConfirmButton(isEnabled: !ticked.isEmpty && (owner != nil || ownerIsSuggested)) { split() }
            }
        }
        .recordErrorAlert("Could Not Split", message: $errorMessage)
        .onAppear {
            if ticked.isEmpty { ticked = Set(initiallyTicked) }
            if owner == nil, !ownerIsSuggested, suggestedName != nil {
                if let existing = suggestedAttendee { owner = existing } else { ownerIsSuggested = true }
            }
        }
        .onDisappear { player.stop() }
    }

    private func toggle(_ id: UUID) {
        if ticked.contains(id) { ticked.remove(id) } else { ticked.insert(id) }
    }

    private func split() {
        do {
            let person: Speaker
            if let owner {
                person = owner
            } else if ownerIsSuggested, let suggestedName {
                // Adds them to the meeting, reusing a person of that name from other meetings.
                person = try MeetingPeopleEditor.addNewAttendee(name: suggestedName, email: nil, role: nil,
                                                                meeting: meeting, context: context)
            } else {
                return
            }
            try MeetingPeopleEditor.split(Array(ticked), of: row, to: person, meeting: meeting,
                                          context: context, store: store)
            onDone()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
