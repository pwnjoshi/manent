import SwiftUI
import SwiftData

/// Edit a person's name, in this meeting only or everywhere.
@MainActor
struct MeetingPersonNameScreen: View {
    let meeting: Meeting
    let person: Speaker
    /// Called after a "This Meeting Only" rename, which replaces the person, so the person page closes.
    let onReplaced: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appEnvironment) private var services
    private var store: MeetingRecordStore { services.records }
    @State private var name = ""
    @State private var everywhere = false
    @State private var errorMessage: String?
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Name", text: $name)
                    .font(.body)
                    .textContentType(.name)
                    .submitLabel(.done)
                    .focused($focused)
                    .onSubmit(save)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .recordCardBackground()
                PeopleSectionTitle(text: "Apply to")
                PeopleCard {
                    scopeRow("This Meeting Only", detail: nil, selected: !everywhere) { everywhere = false }
                    PeopleRowDivider(leading: 16)
                    scopeRow("Everywhere", detail: "Contacts and past meetings", selected: everywhere) { everywhere = true }
                }
                Text("\u{201C}This meeting only\u{201D} fixes a spelling or nickname in these minutes. \u{201C}Everywhere\u{201D} also updates the contact and every past meeting with \(MeetingRecordFormatting.firstName(person.name)).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Name")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                PrepConfirmButton(isEnabled: !name.trimmingCharacters(in: .whitespaces).isEmpty) { save() }
            }
        }
        .recordErrorAlert("Could Not Rename", message: $errorMessage)
        .onAppear {
            name = person.name
            focused = true
        }
    }

    private func scopeRow(_ title: String, detail: String?, selected: Bool,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).font(.body).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                if selected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.Colors.manentAccent)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != person.name else { dismiss(); return }
        do {
            if everywhere {
                let previous = person.name
                try MeetingPeopleEditor.updatePerson(person, name: trimmed, email: person.email, role: person.role,
                                                     meeting: meeting, context: context)
                MeetingPeopleEditor.logChange("\(previous) is now \(trimmed)", meeting: meeting, store: store)
                dismiss()
            } else {
                try MeetingPeopleEditor.renameInThisMeeting(person, to: trimmed, meeting: meeting,
                                                            context: context, store: store)
                onReplaced()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
