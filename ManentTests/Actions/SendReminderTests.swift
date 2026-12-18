import XCTest
@testable import Manent

/// The reminder text and the hand-off links of Send Reminder (Figma S6). Invented names only.
@MainActor
final class SendReminderTests: XCTestCase {
    func testDefaultMessageNamesTheOwnerTaskAndDueDay() {
        let owner = Speaker(name: "Lena Fox")
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        let item = ActionItem(title: "Send the checklist", dueDate: due, assignee: owner)
        let message = SendReminderSheet.defaultMessage(for: item, now: due.addingTimeInterval(86_400))
        XCTAssertTrue(message.hasPrefix("Hi Lena, a quick reminder about \u{201C}Send the checklist\u{201D}."))
        XCTAssertTrue(message.contains("It was due"))
    }

    func testEmailLinkCarriesAddressSubjectAndBody() throws {
        let url = try XCTUnwrap(ReminderChannel.email.url(text: "Hello there", email: "lena@example.com",
                                                           subject: "Reminder"))
        XCTAssertEqual(url.scheme, "mailto")
        XCTAssertTrue(url.absoluteString.contains("lena@example.com"))
        XCTAssertTrue(url.absoluteString.contains("Hello%20there"))
    }

    func testWhatsAppLinkUsesTheWebHandOff() throws {
        let url = try XCTUnwrap(ReminderChannel.whatsApp.url(text: "Hi", email: nil, subject: ""))
        XCTAssertEqual(url.host, "wa.me")
    }
}
