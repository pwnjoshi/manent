import SwiftUI
import SwiftData

/// One person in one meeting.
///
/// Name, role, attendance, email and whether they receive the minutes; their voice with
/// "Reassign This Voice"; and the two removals: their lines or the person (removal is blocked
/// while they still own actions or decisions).
@MainActor
struct MeetingPersonScreen: View {
    let meeting: Meeting
    let person: Speaker
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appEnvironment) private var services
    private var store: MeetingRecordStore { services.records }
    @State private var player = VoiceSamplePlayer()
    @State private var openVoice: MeetingVoiceRow?
    @State private var editsEmail = false
    @State private var emailDraft = ""
    @State private var confirmsRedaction = false
    @State private var confirmsRemoval = false
    @State private var blockedOwnership: MeetingPersonOwnership?
    @State private var showsReassign = false
    @State private var errorMessage: String?

    private var record: MeetingRecordData { store.record(for: meeting.id) }
    private var firstName: String { MeetingRecordFormatting.firstName(person.name) }
    private var lineCount: Int { MeetingPeopleEditor.segments(of: person, in: meeting).count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                detailsCard
                voiceSection
                removalCard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $editsName) {
            MeetingPersonNameScreen(meeting: meeting, person: person) { dismiss() }
        }
        .sheet(item: $openVoice) { row in
            MeetingVoiceSheet(meeting: meeting, row: row)
        }
        .sheet(isPresented: $showsReassign) {
            MeetingReassignWorkSheet(meeting: meeting, person: person)
        }
        .alert("Email", isPresented: $editsEmail) {
            TextField("name@example.com", text: $emailDraft)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
            Button("Cancel", role: .cancel) {}
            Button("Save") { saveEmail() }
        } message: {
            Text("Used to send \(firstName) the minutes.")
        }
        .alert("Remove \(firstName)\u{2019}s Lines?", isPresented: $confirmsRedaction) {
            Button("Remove Lines", role: .destructive) {
                run { try MeetingPeopleEditor.redactLines(of: person, meeting: meeting, context: context, store: store) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(firstName)\u{2019}s \(lineCount == 1 ? "line becomes" : "\(lineCount) lines become") \u{201C}\(MeetingPeopleEditor.redactedLineText)\u{201D} in the transcript. This can\u{2019}t be undone. The recording itself is not changed.")
        }
        .alert("Reassign \(firstName)\u{2019}s Work First", isPresented: Binding(
            get: { blockedOwnership != nil }, set: { if !$0 { blockedOwnership = nil } })) {
            Button("Reassign\u{2026}") { showsReassign = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(firstName) owns \(blockedOwnership?.sentence ?? "work") in this meeting. Give them to someone else, then remove \(firstName).")
        }
        .alert("Remove \(firstName) From This Meeting?", isPresented: $confirmsRemoval) {
            Button("Remove", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(firstName) stays in your contacts and in other meetings.")
        }
        .recordErrorAlert("Could Not Update People", message: $errorMessage)
        .onDisappear { player.stop() }
    }

    @State private var editsName = false

    // MARK: Header

    private var header: some View {
        VStack(spacing: 6) {
            Text(person.initials)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(Color(hex: person.avatarColorHex), in: Circle())
                .accessibilityHidden(true)
            Text(person.name)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text("\(meeting.title) \u{00B7} \(meeting.createdAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    // MARK: Details

    private var detailsCard: some View {
        let status = MeetingAttendanceBook.status(of: person, in: meeting, record: record,
                                                  sidecars: services.momSidecars, studio: services.minutesStudio)
        let chairID = services.momSidecars.sidecar(for: meeting.id).chairpersonID
        let role = MeetingPeopleDirectory.roleTitle(for: person, chairID: chairID)
        return PeopleCard {
            Button { editsName = true } label: {
                detailRow("Name", value: person.name, accessory: "chevron.right")
            }
            .buttonStyle(.plain)
            PeopleRowDivider(leading: 16)
            Menu {
                ForEach(MeetingPeopleDirectory.roleChoices, id: \.self) { choice in
                    Button { setRole(choice) } label: {
                        if choice == role { Label(choice, systemImage: "checkmark") } else { Text(choice) }
                    }
                }
            } label: {
                detailRow("Role", value: role, accessory: "chevron.up.chevron.down")
            }
            .buttonStyle(.plain)
            PeopleRowDivider(leading: 16)
            Menu {
                Section {
                    ForEach(MeetingAttendance.presentChoices) { choice in attendanceButton(choice, current: status) }
                }
                Section {
                    ForEach(MeetingAttendance.absentChoices) { choice in attendanceButton(choice, current: status) }
                }
            } label: {
                detailRow("Attendance", value: status.label, accessory: "chevron.up.chevron.down")
            }
            .buttonStyle(.plain)
            PeopleRowDivider(leading: 16)
            Button {
                emailDraft = person.email ?? ""
                editsEmail = true
            } label: {
                let email = (person.email ?? "").trimmingCharacters(in: .whitespaces)
                detailRow("Email", value: email.isEmpty ? "Add" : email, valueIsAction: email.isEmpty)
            }
            .buttonStyle(.plain)
            PeopleRowDivider(leading: 16)
            Toggle("Receives Minutes", isOn: Binding(
                get: { record.receivesMinutes(person.id) },
                set: { on in run { try MeetingPeopleEditor.setReceivesMinutes(on, person: person, meeting: meeting, store: store) } }
            ))
            .tint(.green)
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
        }
    }

    private func detailRow(_ title: String, value: String, accessory: String? = nil,
                           valueIsAction: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.body).foregroundStyle(.primary)
            Spacer(minLength: 8)
            Text(value)
                .font(.body)
                .foregroundStyle(valueIsAction ? Theme.Colors.manentAccent : Color.secondary)
                .lineLimit(1)
            if let accessory {
                Image(systemName: accessory)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func attendanceButton(_ choice: MeetingAttendance, current: MeetingAttendance) -> some View {
        Button {
            run {
                try MeetingAttendanceBook.set(choice, for: person, in: meeting, context: context, store: store,
                                              sidecars: services.momSidecars, studio: services.minutesStudio)
                MeetingPeopleEditor.logChange("\(person.name) marked \(choice.label.lowercased())", meeting: meeting, store: store)
            }
        } label: {
            if choice == current { Label(choice.menuTitle, systemImage: "checkmark") } else { Text(choice.menuTitle) }
        }
    }

    // MARK: Voice

    @ViewBuilder
    private var voiceSection: some View {
        if let voice = MeetingPeopleEditor.voiceRow(for: person, in: meeting, record: record) {
            PeopleSectionTitle(text: "Voice")
            PeopleCard {
                if let sample = MeetingVoiceSamples.samples(for: voice, in: meeting, limit: 1).first {
                    PeopleClipRow(sample: sample, canPlay: meeting.resolvedAudioFileURL != nil,
                                  isPlaying: player.isPlaying(sample),
                                  caption: "\(voice.label) \u{00B7} \(voiceSummary(voice, in: meeting))") {
                        guard let url = meeting.resolvedAudioFileURL else { return }
                        player.toggle(sample, audioURL: url)
                    }
                    PeopleRowDivider(leading: 16)
                }
                Button { openVoice = voice } label: {
                    Text("Not \(firstName)? Reassign This Voice")
                        .font(.body)
                        .foregroundStyle(Theme.Colors.manentAccent)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        .padding(.horizontal, 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Removal

    private var removalCard: some View {
        PeopleCard {
            if lineCount > 0 {
                PeopleActionRow(title: "Remove \(firstName)\u{2019}s Lines\u{2026}", role: .destructive) {
                    confirmsRedaction = true
                }
                PeopleRowDivider(leading: 16)
            }
            PeopleActionRow(title: "Remove From Meeting", role: .destructive) { requestRemoval() }
        }
    }

    private func requestRemoval() {
        let ownership = MeetingPeopleEditor.ownership(of: person, in: meeting, record: record)
        if !ownership.isEmpty {
            blockedOwnership = ownership
        } else if !MeetingPeopleEditor.canRemove(person, from: meeting) {
            errorMessage = MeetingPeopleError.spokeInMeeting(person.name).errorDescription
        } else {
            confirmsRemoval = true
        }
    }

    private func remove() {
        run {
            try MeetingPeopleEditor.removeAttendee(person, from: meeting, context: context)
            MeetingPeopleEditor.logChange("\(person.name) removed from the meeting", meeting: meeting, store: store)
            dismiss()
        }
    }

    // MARK: Edits

    private func setRole(_ role: String) {
        let sidecars = services.momSidecars
        run {
            if role == "Chair" {
                try sidecars.update(meeting.id) { $0.chairpersonID = person.id.uuidString }
            } else {
                if sidecars.sidecar(for: meeting.id).chairpersonID == person.id.uuidString {
                    try sidecars.update(meeting.id) { $0.chairpersonID = nil }
                }
                try MeetingPeopleEditor.updatePerson(person, name: person.name, email: person.email, role: role,
                                                     meeting: meeting, context: context)
            }
        }
    }

    private func saveEmail() {
        run {
            try MeetingPeopleEditor.updatePerson(person, name: person.name, email: emailDraft, role: person.role,
                                                 meeting: meeting, context: context)
        }
    }

    private func run(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}
