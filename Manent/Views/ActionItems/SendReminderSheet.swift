import SwiftUI
import UIKit

/// Where a reminder is handed over. Manent never sends anything itself; it opens the chosen app with
/// the message filled in, and the person sends it there.
enum ReminderChannel: String, CaseIterable, Identifiable {
    case message
    case email
    case whatsApp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .message: return "Message"
        case .email: return "Email"
        case .whatsApp: return "WhatsApp"
        }
    }

    /// The URL that opens the app with `text` ready to send, or nil when it cannot be built.
    func url(text: String, email: String?, subject: String) -> URL? {
        var components: URLComponents
        switch self {
        case .message:
            // "sms:" with only a body leaves the recipient for the person to pick in Messages.
            return URL(string: "sms:&body=" + (text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""))
        case .email:
            components = URLComponents()
            components.scheme = "mailto"
            components.path = email ?? ""
            components.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: text)]
        case .whatsApp:
            components = URLComponents(string: "https://wa.me/") ?? URLComponents()
            components.queryItems = [URLQueryItem(name: "text", value: text)]
        }
        return components.url
    }
}

/// A friendly nudge to the owner of an action: who it goes to, how, and an
/// editable message. Sending opens Messages, Mail or WhatsApp with the message ready.
@MainActor
struct SendReminderSheet: View {
    let item: ActionItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var channel: ReminderChannel = .message
    @State private var text: String
    @State private var errorMessage: String?

    init(item: ActionItem) {
        self.item = item
        _text = State(initialValue: Self.defaultMessage(for: item))
    }

    /// "Hi Lena, a quick reminder about “Send the checklist” from Garden club. It was due Mon 9 Nov. Could you share it today? Thanks!"
    static func defaultMessage(for item: ActionItem, now: Date = Date()) -> String {
        let first = item.assignee.map { MeetingRecordFormatting.firstName($0.name) }
        var message = first.map { "Hi \($0), a" } ?? "A"
        message += " quick reminder about \u{201C}\(item.title)\u{201D}"
        if let meeting = item.meeting { message += " from \(meeting.title)" }
        message += "."
        if let due = item.dueDate {
            let day = due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            message += due < now ? " It was due \(day)." : " It\u{2019}s due \(day)."
        }
        message += " Could you share an update? Thanks!"
        return message
    }

    private var email: String? {
        let value = item.assignee?.email?.trimmingCharacters(in: .whitespaces) ?? ""
        return value.isEmpty ? nil : value
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let person = item.assignee {
                        PeopleCard {
                            MeetingPersonRow(initials: person.initials, colorHex: person.avatarColorHex,
                                             name: person.name, detail: email ?? "No email saved", showsChevron: false)
                        }
                    }
                    Picker("Send with", selection: $channel) {
                        ForEach(ReminderChannel.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    TextEditor(text: $text)
                        .font(.body)
                        .frame(minHeight: 160)
                        .scrollContentBackground(.hidden)
                        .padding(12)
                        .background(Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: Spacing.Radius.card, style: .continuous))
                        .accessibilityLabel("Reminder message")
                    Text("You can edit the message. It opens in \(channel.title == "Email" ? "Mail" : channel.title), ready to send; Manent never sends anything on its own.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Send Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { PrepCloseButton { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", systemImage: "paperplane.fill") { send() }
                        .labelStyle(.iconOnly)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert("Couldn\u{2019}t Open \(channel.title)", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .tint(Theme.Colors.manentAccent)
    }

    private func send() {
        guard let url = channel.url(text: text, email: email, subject: "Reminder: \(item.title)") else {
            errorMessage = "The message could not be prepared."
            return
        }
        openURL(url) { accepted in
            if accepted {
                dismiss()
            } else {
                errorMessage = "\(channel.title) is not available on this iPhone. Try another option."
            }
        }
    }
}
