import SwiftUI
import SwiftData

/// What changed in the people list since the minutes were shared, and who will get the corrected copy
/// ("Send Correction"). Sending opens the usual Send sheet; its message starts with
/// `MinutesCorrection.preface`, so recipients see a one-line summary of what changed.
@MainActor
struct MinutesCorrectionSheet: View {
    let meeting: Meeting
    let userName: String?
    /// Opens the Send sheet. Called after this sheet closes.
    let onSend: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appEnvironment) private var services
    private var store: MeetingRecordStore { services.records }

    private var record: MeetingRecordData { store.record(for: meeting.id) }

    /// Emails that already received a copy.
    private var previousEmails: Set<String> {
        Set(record.shares.flatMap(\.recipients).compactMap { $0.email?.lowercased() })
    }

    private var recipients: [Speaker] {
        let people = meeting.namedAttendees.filter { record.receivesMinutes($0.id) }
        return MinutesSendPlan.candidates(from: people, userName: userName)
    }

    /// Present attendees with no email, who will not get the correction.
    private var skipped: [Speaker] {
        meeting.namedAttendees.filter { person in
            person.name != userName && record.receivesMinutes(person.id)
                && (person.email ?? "").trimmingCharacters(in: .whitespaces).isEmpty
                && MeetingAttendanceBook.status(of: person, in: meeting, record: record,
                                                sidecars: services.momSidecars, studio: services.minutesStudio).isPresent
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PeopleSectionTitle(text: "What changed")
                    PeopleCard {
                        ForEach(Array(record.changesSinceShare.enumerated()), id: \.offset) { index, change in
                            if index > 0 { PeopleRowDivider(leading: 16) }
                            Text(change)
                                .font(.body)
                                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                .padding(.horizontal, 16)
                        }
                    }
                    PeopleSectionTitle(text: "Send to")
                    PeopleCard {
                        if recipients.isEmpty {
                            Text("No one in this meeting has an email address yet.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                .padding(.horizontal, 16)
                        }
                        ForEach(Array(recipients.enumerated()), id: \.element.id) { index, person in
                            if index > 0 { PeopleRowDivider() }
                            let hadCopy = previousEmails.contains((person.email ?? "").lowercased())
                            MeetingPersonRow(initials: person.initials, colorHex: person.avatarColorHex, name: person.name,
                                             detail: hadCopy ? "Has the old version" : "New \u{00B7} first time receiving",
                                             showsChevron: false)
                        }
                    }
                    Text(footnote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Send Correction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { PrepCloseButton { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    PrepConfirmButton {
                        dismiss()
                        onSend()
                    }
                }
            }
        }
        .tint(Theme.Colors.manentAccent)
    }

    private var footnote: String {
        var text = "Recipients get the updated minutes marked \u{201C}Corrected\u{201D} and a one-line summary of what changed. You choose the final recipients on the next screen."
        if !skipped.isEmpty {
            let names = MeetingRecordFormatting.joinedNames(skipped.map { MeetingRecordFormatting.firstName($0.name) })
            text += " \(names) \(skipped.count == 1 ? "has" : "have") no email, so \(skipped.count == 1 ? "is" : "are") skipped."
        }
        return text
    }
}

/// The text that starts a corrected copy of the minutes.
enum MinutesCorrection {
    /// "Corrected minutes. What changed: …", or nil when nothing changed since the last share.
    static func preface(for record: MeetingRecordData) -> String? {
        guard !record.shares.isEmpty, !record.changesSinceShare.isEmpty else { return nil }
        let lines = record.changesSinceShare.map { "\u{2022} \($0)" }.joined(separator: "\n")
        return "Corrected minutes. What changed since the last copy:\n\(lines)"
    }

    /// `body` with the correction preface in front when there is one.
    static func apply(to body: String, record: MeetingRecordData) -> String {
        guard let preface = preface(for: record) else { return body }
        return preface + "\n\n" + body
    }
}
