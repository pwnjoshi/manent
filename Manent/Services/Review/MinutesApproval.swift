import Foundation
import Observation

// MARK: - Review checklist

/// The meeting counts the approval checklist is judged from, taken from a `Meeting` by `make(from:)`.
public struct ApprovalChecklistInput: Equatable, Sendable {
    public var minutesNeedFinalization: Bool
    public var participantCount: Int
    public var unnamedSpeakerCount: Int
    public var pendingTaskSuggestionCount: Int

    public init(minutesNeedFinalization: Bool, participantCount: Int, unnamedSpeakerCount: Int,
                pendingTaskSuggestionCount: Int) {
        self.minutesNeedFinalization = minutesNeedFinalization
        self.participantCount = participantCount
        self.unnamedSpeakerCount = unnamedSpeakerCount
        self.pendingTaskSuggestionCount = pendingTaskSuggestionCount
    }

    @MainActor
    public static func make(from meeting: Meeting) -> ApprovalChecklistInput {
        ApprovalChecklistInput(
            minutesNeedFinalization: meeting.minutesNeedFinalization == true,
            participantCount: meeting.participants.count,
            unnamedSpeakerCount: meeting.participants.count - meeting.namedAttendees.count,
            pendingTaskSuggestionCount: meeting.pendingTaskSuggestions.count)
    }
}

/// One line of the approval checklist: what is checked, a detail sentence and whether it passed.
public struct ApprovalCheck: Equatable, Sendable, Identifiable {
    /// Which check this is: minutes finalized, speakers named or suggested tasks reviewed.
    public enum Kind: String, Sendable { case minutesFinalized, speakersNamed, tasksReviewed }
    public let kind: Kind
    public let title: String
    public let detail: String
    public let passed: Bool
    public var id: String { kind.rawValue }
}

/// The checks run before minutes are sent for approval; any failure means the minutes need review first.
public struct ApprovalChecklist: Equatable, Sendable {
    public let checks: [ApprovalCheck]

    public var failedChecks: [ApprovalCheck] { checks.filter { !$0.passed } }
    /// True when at least one check fails, which blocks submission.
    public var requiresReview: Bool { !failedChecks.isEmpty }

    public static func evaluate(_ input: ApprovalChecklistInput) -> ApprovalChecklist {
        let finalized = !input.minutesNeedFinalization
        let speakersNamed = input.participantCount > 0 && input.unnamedSpeakerCount == 0
        let tasksReviewed = input.pendingTaskSuggestionCount == 0

        let speakerDetail: String
        if input.participantCount == 0 {
            speakerDetail = "No speakers are saved for this meeting."
        } else if input.unnamedSpeakerCount > 0 {
            speakerDetail = input.unnamedSpeakerCount == 1
                ? "1 speaker still has a recording label."
                : "\(input.unnamedSpeakerCount) speakers still have recording labels."
        } else {
            speakerDetail = "Every speaker has a name."
        }

        let taskDetail: String
        if tasksReviewed {
            taskDetail = "No suggested tasks are waiting."
        } else {
            taskDetail = input.pendingTaskSuggestionCount == 1
                ? "1 suggested task is waiting for review."
                : "\(input.pendingTaskSuggestionCount) suggested tasks are waiting for review."
        }

        return ApprovalChecklist(checks: [
            ApprovalCheck(kind: .minutesFinalized, title: "Minutes finalized",
                          detail: finalized ? "These minutes are marked ready for review."
                                            : "Review and finalize the minutes first.",
                          passed: finalized),
            ApprovalCheck(kind: .speakersNamed, title: "All speakers named",
                          detail: speakerDetail, passed: speakersNamed),
            ApprovalCheck(kind: .tasksReviewed, title: "Suggested tasks reviewed",
                          detail: taskDetail, passed: tasksReviewed)
        ])
    }
}

// MARK: - Sent version

/// Identifies which exact minutes text was sent for approval.
public enum MinutesApprovalText {
    /// Short fingerprint of the exact text that was sent.
    public static func versionTag(for text: String) -> String {
        String(Data(text.utf8).sha256Hex.prefix(8))
    }
}

// MARK: - Local record

/// A local note that minutes were sent to a reviewer: who, when, how, and which version of the text.
public struct MinutesApprovalRecord: Codable, Equatable, Identifiable, Sendable {
    /// How the minutes were sent: Mail or the share sheet.
    public enum Channel: String, Codable, Sendable { case mail, shareSheet }

    public var id: UUID
    public var meetingID: UUID
    public var reviewerName: String
    public var reviewerEmail: String?
    public var sentAt: Date
    public var channel: Channel
    public var versionTag: String

    public init(id: UUID = UUID(), meetingID: UUID, reviewerName: String, reviewerEmail: String?,
                sentAt: Date = Date(), channel: Channel, versionTag: String) {
        self.id = id
        self.meetingID = meetingID
        self.reviewerName = reviewerName
        self.reviewerEmail = reviewerEmail
        self.sentAt = sentAt
        self.channel = channel
        self.versionTag = versionTag
    }
}

/// Small JSON file in Application Support, keyed by meeting UUID. Stays on this iPhone.
@MainActor
@Observable
public final class MinutesApprovalStore {
    public static let shared = MinutesApprovalStore()

    private let fileURL: URL
    private var loadFailure: String?
    public private(set) var recordsByMeeting: [String: [MinutesApprovalRecord]]
    public private(set) var lastSaveError: String?

    public init(fileURL: URL? = nil) {
        let url = fileURL ?? MinutesApprovalStore.defaultURL()
        self.fileURL = url
        if FileManager.default.fileExists(atPath: url.path) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            do {
                let data = try Data(contentsOf: url)
                self.recordsByMeeting = data.isEmpty ? [:] : try decoder.decode([String: [MinutesApprovalRecord]].self, from: data)
            } catch {
                self.recordsByMeeting = [:]
                self.loadFailure = error.localizedDescription
            }
        } else {
            self.recordsByMeeting = [:]
        }
    }

    private static func defaultURL() -> URL {
        let base = URL.applicationSupportDirectory
        return base.appendingPathComponent("Manent", isDirectory: true)
            .appendingPathComponent("MinutesApprovals.json")
    }

    /// Newest first.
    public func records(for meetingID: UUID) -> [MinutesApprovalRecord] {
        (recordsByMeeting[meetingID.uuidString] ?? []).sorted { $0.sentAt > $1.sentAt }
    }

    public func add(_ record: MinutesApprovalRecord) {
        guard loadFailure == nil else {
            lastSaveError = SidecarStoreError.corrupt("Approval history").localizedDescription
            return
        }
        var list = recordsByMeeting[record.meetingID.uuidString] ?? []
        list.append(record)
        recordsByMeeting[record.meetingID.uuidString] = list
        do { try persist() }
        catch { lastSaveError = error.localizedDescription }
    }

    public func remove(meetingID: UUID) throws {
        if loadFailure != nil { throw SidecarStoreError.corrupt("Approval history") }
        let previous = recordsByMeeting.removeValue(forKey: meetingID.uuidString)
        guard previous != nil else { return }
        do { try persist() }
        catch {
            recordsByMeeting[meetingID.uuidString] = previous
            throw error
        }
    }

    public func eraseAll() throws {
        let previous = recordsByMeeting
        recordsByMeeting.removeAll()
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            loadFailure = nil
            lastSaveError = nil
        } catch {
            recordsByMeeting = previous
            lastSaveError = error.localizedDescription
            throw error
        }
    }

    public var isEmpty: Bool { recordsByMeeting.isEmpty }

    private func persist() throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(recordsByMeeting).write(to: fileURL, options: .atomic)
        lastSaveError = nil
    }
}
