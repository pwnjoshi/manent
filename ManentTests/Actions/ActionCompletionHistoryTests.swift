import XCTest
import SwiftData
@testable import Manent

/// Done / not done changes ask first, can be undone, and are kept in the task's history. Invented names only.
@MainActor
final class ActionCompletionHistoryTests: XCTestCase {
    private func container() throws -> ModelContainer {
        try ModelContainer(for: Meeting.self, TranscriptSegment.self, Speaker.self, Summary.self,
                           ActionItem.self, Note.self, Tag.self, Folder.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    func testChangesAreRecordedNewestFirstAndUndoIsRecordedToo() throws {
        let store = try container()
        let item = ActionItem(title: "Send the checklist")
        store.mainContext.insert(item)
        let history = ActionCompletionHistory(fileURL: nil)
        let start = Date(timeIntervalSince1970: 1_800_000_000)

        try ActionCompletion.set(item, done: true, place: .actionsList, context: store.mainContext, history: history, now: start)
        XCTAssertTrue(item.isCompleted)
        XCTAssertNotNil(item.completedAt)
        try ActionCompletion.set(item, done: false, place: .undo, context: store.mainContext, history: history,
                                 now: start.addingTimeInterval(4))
        XCTAssertFalse(item.isCompleted)
        XCTAssertNil(item.completedAt)

        XCTAssertEqual(history.events(for: item.id), [
            ActionCompletionEvent(done: false, at: start.addingTimeInterval(4), place: .undo),
            ActionCompletionEvent(done: true, at: start, place: .actionsList)
        ])
    }

    func testSettingTheSameStateRecordsNothing() throws {
        let store = try container()
        let item = ActionItem(title: "Book the hall")
        store.mainContext.insert(item)
        let history = ActionCompletionHistory(fileURL: nil)
        try ActionCompletion.set(item, done: false, place: .taskDetail, context: store.mainContext, history: history)
        XCTAssertTrue(history.events(for: item.id).isEmpty)
    }

    func testHistoryIsCappedPersistedAndErased() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = ActionCompletionHistory.storeURL(applicationSupportRoot: directory)
        let id = UUID()
        let history = ActionCompletionHistory(fileURL: url)
        for index in 0..<(ActionCompletionHistory.maxEventsPerAction + 5) {
            try history.record(ActionCompletionEvent(done: index.isMultiple(of: 2), at: Date(timeIntervalSince1970: Double(index)),
                                                     place: .actionsList), for: id)
        }
        let reloaded = ActionCompletionHistory(fileURL: url)
        XCTAssertEqual(reloaded.events(for: id).count, ActionCompletionHistory.maxEventsPerAction)
        XCTAssertEqual(reloaded.events(for: id).first?.at, Date(timeIntervalSince1970: 24))

        try reloaded.remove(actionItemIDs: [id])
        XCTAssertTrue(reloaded.isEmpty)
        try reloaded.record(ActionCompletionEvent(done: true, at: Date(), place: .vidur), for: id)
        try reloaded.eraseAll()
        XCTAssertTrue(reloaded.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testConfirmationWording() {
        let item = ActionItem(title: "Send the checklist", assignee: Speaker(name: "Lena Fox"))
        let done = ActionCompletionRequest.toggle(item)
        XCTAssertTrue(done.done)
        XCTAssertEqual(ActionCompletionConfirmation.title(for: done), "Mark as Done?")
        let message = ActionCompletionConfirmation.message(for: done, waitingOnOthers: true)
        XCTAssertTrue(message.contains("\u{201C}Send the checklist\u{201D}"), message)
        XCTAssertTrue(message.contains("Lena usually marks this done"), message)
        XCTAssertTrue(message.contains("undo"), message)

        item.isCompleted = true
        let reopen = ActionCompletionRequest.toggle(item)
        XCTAssertFalse(reopen.done)
        XCTAssertEqual(ActionCompletionConfirmation.title(for: reopen), "Mark as Not Done?")
        XCTAssertFalse(ActionCompletionConfirmation.message(for: reopen, waitingOnOthers: true).contains("usually"))
    }
}
