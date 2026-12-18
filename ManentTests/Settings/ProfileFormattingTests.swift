import XCTest
import SwiftData
@testable import Manent

@MainActor
final class ProfileFormattingTests: XCTestCase {
    func testOrganizationDetailsRoundTripAndErase() throws {
        let suite = "org-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = OrganizationProfileStore()
        XCTAssertEqual(store.load(defaults: defaults), OrganizationDetails())
        var details = OrganizationDetails()
        details.address = "Bengaluru 560103"
        details.phone = "+91 80 0000 0000"
        details.email = "office@example.com"
        store.save(details, defaults: defaults)
        XCTAssertEqual(store.load(defaults: defaults), details)
        XCTAssertEqual(details.contactLine, "+91 80 0000 0000 \u{00B7} office@example.com")
        store.eraseAll(defaults: defaults)
        XCTAssertEqual(store.load(defaults: defaults), OrganizationDetails())
    }

    func testExportSelectionKeepsOnlyFinalizedMeetingsInRange() throws {
        let container = try ModelContainerFactory.createInMemoryContainer()
        let context = container.mainContext
        let recent = Meeting(title: "Recent", createdAt: Date().addingTimeInterval(-86_400), duration: 600, status: .completed)
        let old = Meeting(title: "Old", createdAt: Date().addingTimeInterval(-86_400 * 90), duration: 600, status: .completed)
        let notFinal = Meeting(title: "Draft", createdAt: Date(), duration: 600, status: .completed)
        context.insert(recent)
        context.insert(old)
        context.insert(notFinal)
        XCTAssertFalse(ExportAllSelection.isFinalized(notFinal))
        XCTAssertEqual(ExportAllRange.lastMonth.cutoff() != nil, true)
        XCTAssertNil(ExportAllRange.allTime.cutoff())
        // Without summaries nothing is finalized.
        XCTAssertTrue(ExportAllSelection.meetings(from: [recent, old, notFinal], range: .allTime).isEmpty)
    }

    func testContactsDirectoryExcludesVoiceLabelsAndDuplicates() throws {
        let container = try ModelContainerFactory.createInMemoryContainer()
        let context = container.mainContext
        let lena = Speaker(name: "Lena Fox", email: "lena@example.com")
        let lenaDuplicate = Speaker(name: "lena fox")
        let omar = Speaker(name: "Omar Pike", role: "Finance")
        let voice = Speaker(name: "Speaker 1")
        for speaker in [lena, lenaDuplicate, omar, voice] { context.insert(speaker) }
        let all = ContactsDirectory.people(from: [lena, lenaDuplicate, omar, voice], query: "")
        XCTAssertEqual(all.map(\.name), ["Lena Fox", "Omar Pike"])
        XCTAssertEqual(ContactsDirectory.people(from: all, query: "financ").map(\.name), ["Omar Pike"])
        XCTAssertEqual(ContactsDirectory.people(from: all, query: "lena@").map(\.name), ["Lena Fox"])
    }

    func testPreferredMinutesFormatDefaultsToAutomaticAndReadsStoredChoice() throws {
        let suite = "format-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(MinutesFormat.preferred(defaults: defaults))
        defaults.set("", forKey: MinutesFormat.preferenceKey)
        XCTAssertNil(MinutesFormat.preferred(defaults: defaults))
        defaults.set(MinutesFormat.briefNote.rawValue, forKey: MinutesFormat.preferenceKey)
        XCTAssertEqual(MinutesFormat.preferred(defaults: defaults), .briefNote)
    }

    func testProfileFormattingPreservesLongVisibleValues() {
        let name = "  Dr. Chandrashekhar Venkataraman  "
        let role = "Senior Director of Product Design and Applied Intelligence"
        XCTAssertTrue(ProfileFormatting.isValidName(name))
        XCTAssertEqual(ProfileFormatting.cleaned(name), "Dr. Chandrashekhar Venkataraman")
        XCTAssertEqual(
            ProfileFormatting.shownOnMinutes(name: name, role: role),
            "Dr. Chandrashekhar Venkataraman, Senior Director of Product Design and Applied Intelligence"
        )
    }

    func testProfileFormattingRejectsWhitespaceAndNewlineOnlyName() {
        XCTAssertFalse(ProfileFormatting.isValidName("  \n\t  "))
        XCTAssertEqual(ProfileFormatting.shownOnMinutes(name: " \n ", role: "Director"), "Your name")
    }

    func testProfileRecordedDurationFormattingHandlesBounds() {
        XCTAssertEqual(ProfileFormatting.recordedDurationText(seconds: -10), "0 m")
        XCTAssertEqual(ProfileFormatting.recordedDurationText(seconds: 3_600), "1 h")
        XCTAssertEqual(ProfileFormatting.recordedDurationText(seconds: 3_600 * 987), "987 h")
    }
}