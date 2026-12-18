import SwiftUI
import SwiftData

/// Something about the people list worth a look before the minutes go out.
struct MinutesShareCheck: Identifiable, Equatable {
    /// What is worth checking about the person.
    enum Kind: Equatable {
        /// Present, should receive the minutes, but has no email address.
        case missingEmail
        /// Listed as present but never spoke; worth confirming they really attended.
        case silentAttendee
    }

    let person: Speaker
    let kind: Kind
    var id: String { "\(person.id.uuidString)-\(kind)" }

    var detail: String {
        switch kind {
        case .missingEmail: return "No email \u{00B7} won\u{2019}t receive the minutes"
        case .silentAttendee: return "Didn\u{2019}t speak \u{00B7} listed as present"
        }
    }

    static func == (lhs: MinutesShareCheck, rhs: MinutesShareCheck) -> Bool { lhs.id == rhs.id }

    /// The checks for one meeting. `userName` is the person sharing, who never needs an email here.
    @MainActor
    static func checks(for meeting: Meeting, record: MeetingRecordData, userName: String?,
                       sidecars: MoMSidecarStore = .shared, studio: MinutesStudioStore = .shared) -> [MinutesShareCheck] {
        var result: [MinutesShareCheck] = []
        for person in meeting.namedAttendees where person.name != userName {
            let status = MeetingAttendanceBook.status(of: person, in: meeting, record: record,
                                                      sidecars: sidecars, studio: studio)
            guard status.isPresent else { continue }
            let email = (person.email ?? "").trimmingCharacters(in: .whitespaces)
            if email.isEmpty && record.receivesMinutes(person.id) {
                result.append(MinutesShareCheck(person: person, kind: .missingEmail))
            }
            if MeetingPeopleEditor.segments(of: person, in: meeting).isEmpty && !meeting.transcriptSegments.isEmpty {
                result.append(MinutesShareCheck(person: person, kind: .silentAttendee))
            }
        }
        return result
    }
}

/// Lists the share checks with a quick fix for each, then lets the user share anyway.
@MainActor
struct MinutesBeforeShareSheet: View {
    let meeting: Meeting
    let userName: String?
    /// Called when the user chooses to go ahead; the caller opens the Send sheet after this one closes.
    let onShare: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appEnvironment) private var services
    private var store: MeetingRecordStore { services.records }
    @State private var acknowledged = Set<String>()
    @State private var emailFor: Speaker?
    @State private var emailDraft = ""
    @State private var errorMessage: String?

    private var checks: [MinutesShareCheck] {
        MinutesShareCheck.checks(for: meeting, record: store.record(for: meeting.id), userName: userName,
                                 sidecars: services.momSidecars, studio: services.minutesStudio)
            .filter { !acknowledged.contains($0.id) }
    }

    var body: some View {
        let checks = self.checks
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(checks.isEmpty ? "Everything looks ready." : "\(checks.count == 1 ? "One thing" : "\(checks.count) things") to check. You can share now and fix them later.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                    if !checks.isEmpty {
                        PeopleCard {
                            ForEach(Array(checks.enumerated()), id: \.element.id) { index, check in
                                if index > 0 { PeopleRowDivider() }
                                checkRow(check)
                            }
                        }
                    }
                    Button { share() } label: {
                        Text("Share Anyway")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Theme.Colors.manentAccent)
                    .padding(.top, 8)
                    if let first = checks.first(where: { $0.kind == .missingEmail }) {
                        Button("Add \(MeetingRecordFormatting.firstName(first.person.name))\u{2019}s Email First") {
                            askEmail(for: first.person)
                        }
                        .font(.body)
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Before You Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { PrepCloseButton { dismiss() } }
            }
            .alert("Email for \(emailFor?.name ?? "")", isPresented: Binding(
                get: { emailFor != nil }, set: { if !$0 { emailFor = nil } })) {
                TextField("name@example.com", text: $emailDraft)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                Button("Cancel", role: .cancel) { emailFor = nil }
                Button("Save") { saveEmail() }
            }
            .recordErrorAlert("Could Not Save Email", message: $errorMessage)
        }
        .tint(Theme.Colors.manentAccent)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func checkRow(_ check: MinutesShareCheck) -> some View {
        HStack(spacing: 8) {
            MeetingPersonRow(initials: check.person.initials, colorHex: check.person.avatarColorHex,
                             name: check.person.name, detail: check.detail, showsChevron: false)
            Button(check.kind == .missingEmail ? "Add Email" : "OK") {
                switch check.kind {
                case .missingEmail: askEmail(for: check.person)
                case .silentAttendee: acknowledged.insert(check.id)
                }
            }
            .font(.subheadline)
            .foregroundStyle(check.kind == .missingEmail ? Theme.Colors.manentAccent : Color.secondary)
            .frame(minWidth: 44, minHeight: 44)
            .padding(.trailing, 12)
        }
    }

    private func askEmail(for person: Speaker) {
        emailDraft = person.email ?? ""
        emailFor = person
    }

    private func saveEmail() {
        guard let person = emailFor else { return }
        emailFor = nil
        do {
            try MeetingPeopleEditor.updatePerson(person, name: person.name, email: emailDraft, role: person.role,
                                                 meeting: meeting, context: context)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func share() {
        dismiss()
        onShare()
    }
}
