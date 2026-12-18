import SwiftUI
import SwiftData

/// Give everything a person owns in this meeting to someone else.
@MainActor
struct MeetingReassignWorkSheet: View {
    let meeting: Meeting
    let person: Speaker
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appEnvironment) private var services
    private var store: MeetingRecordStore { services.records }
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Actions and decisions \(MeetingRecordFormatting.firstName(person.name)) owns in this meeting move to the person you pick.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                    PeopleCard {
                        let others = meeting.namedAttendees.filter { $0.id != person.id }
                        ForEach(Array(others.enumerated()), id: \.element.id) { index, other in
                            if index > 0 { PeopleRowDivider() }
                            Button { reassign(to: other) } label: {
                                MeetingPersonRow(initials: other.initials, colorHex: other.avatarColorHex,
                                                 name: other.name, detail: other.role ?? "Member", showsChevron: false)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Reassign Work")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { PrepCloseButton { dismiss() } }
            }
            .recordErrorAlert("Could Not Reassign", message: $errorMessage)
        }
        .presentationDetents([.medium, .large])
    }

    private func reassign(to other: Speaker) {
        do {
            try MeetingPeopleEditor.reassignWork(from: person, to: other, meeting: meeting, context: context, store: store)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Name a voice as someone new, with their email, role and how they attended.
@MainActor
struct MeetingNewPersonSheet: View {
    let meeting: Meeting
    /// The voice being named, or nil when adding someone who did not speak.
    let voice: MeetingVoiceRow?
    /// A name to start with, such as the one the meeting addressed this voice by.
    var suggestedName: String = ""
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appEnvironment) private var services
    private var store: MeetingRecordStore { services.records }
    @State private var name = ""
    @State private var email = ""
    @State private var role = "Guest"
    @State private var attendance: MeetingAttendance = .phone
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PeopleCard {
                        field("Name", text: $name, content: .name)
                        PeopleRowDivider(leading: 16)
                        field("Email", text: $email, content: .emailAddress)
                    }
                    PeopleCard {
                        pickerRow("Role", selection: role) {
                            ForEach(MeetingPeopleDirectory.roleChoices.filter { $0 != "Chair" }, id: \.self) { choice in
                                Button(choice) { role = choice }
                            }
                        }
                        PeopleRowDivider(leading: 16)
                        pickerRow("Attended", selection: attendance.label) {
                            ForEach(MeetingAttendance.presentChoices) { choice in
                                Button(choice.menuTitle) { attendance = choice }
                            }
                        }
                        if let voice {
                            PeopleRowDivider(leading: 16)
                            HStack {
                                Text("Voice").font(.body)
                                Spacer(minLength: 8)
                                Text("\(voice.label) \u{00B7} \(voice.segmentIDs.count == 1 ? "1 line" : "\(voice.segmentIDs.count) lines")")
                                    .font(.body)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 52)
                        }
                    }
                    Text(footnote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("New Person")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { PrepCloseButton { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    PrepConfirmButton(isEnabled: !name.trimmingCharacters(in: .whitespaces).isEmpty) { save() }
                }
            }
            .recordErrorAlert("Could Not Add Person", message: $errorMessage)
            .onAppear { if name.isEmpty { name = suggestedName } }
        }
    }

    private var footnote: String {
        let first = name.isEmpty ? "this person" : MeetingRecordFormatting.firstName(name)
        let voicePart = voice.map { "\($0.label)\u{2019}s lines will show \(first)\u{2019}s name. " } ?? ""
        return voicePart + "Add an email to send \(first) the minutes; without one, \(first) is listed but not sent anything."
    }

    private func field(_ title: String, text: Binding<String>, content: UITextContentType) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.body)
            TextField(title == "Email" ? "Optional" : "Required", text: text)
                .multilineTextAlignment(.trailing)
                .textContentType(content)
                .keyboardType(content == .emailAddress ? .emailAddress : .default)
                .textInputAutocapitalization(content == .emailAddress ? .never : .words)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
    }

    private func pickerRow<Items: View>(_ title: String, selection: String,
                                        @ViewBuilder items: () -> Items) -> some View {
        HStack {
            Text(title).font(.body)
            Spacer(minLength: 8)
            Menu {
                items()
            } label: {
                HStack(spacing: 4) {
                    Text(selection)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote)
                }
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
    }

    private func save() {
        do {
            let person: Speaker
            if let voice {
                try MeetingPeopleEditor.rename(voice, to: name, meeting: meeting, context: context, store: store)
                guard let named = meeting.namedAttendees.first(where: {
                    MeetingPeopleEditor.sameName($0.name, name)
                }) else { throw MeetingPeopleError.missingTarget }
                person = named
                try MeetingPeopleEditor.updatePerson(person, name: person.name,
                                                     email: (person.email ?? "").isEmpty ? email : person.email,
                                                     role: (person.role ?? "").isEmpty ? role : person.role,
                                                     meeting: meeting, context: context)
                MeetingPeopleEditor.logChange("\(voice.label) is now \(person.name) (\(role.lowercased()))",
                                              meeting: meeting, store: store)
            } else {
                person = try MeetingPeopleEditor.addNewAttendee(name: name, email: email, role: role,
                                                                meeting: meeting, context: context)
            }
            try MeetingAttendanceBook.set(attendance, for: person, in: meeting, context: context, store: store,
                                          sidecars: services.momSidecars, studio: services.minutesStudio)
            dismiss()
            onSaved()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
