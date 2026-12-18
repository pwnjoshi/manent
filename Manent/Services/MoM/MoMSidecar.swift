import Foundation

/// A signed version of the minutes, kept exactly as it was signed, for the version history.
/// Signed versions are never edited or deleted, so the minutes stay auditable.
struct MoMSignedVersion: Codable, Equatable, Identifiable, Sendable {
    /// 1 for the first signature, 2 for the first amendment, and so on.
    var number: Int
    var signedAt: Date
    var signedByName: String
    /// The document text at the moment of signing.
    var text: String

    var id: Int { number }
}

/// Per-meeting MoM data that has no field on the SwiftData models. Stored in `MoMSidecarStore`.
struct MoMSidecar: Codable, Equatable, Sendable {
    var version: Int = 1
    var referenceNumber: String?
    var venue: String?
    var chairpersonID: String?
    var minutesBy: String?
    var style: MoMStyle?
    /// Participant ids shown as "In attendance (invitee)".
    var inviteeIDs: [String] = []
    /// Participant ids shown under "Leave of absence" as leave granted.
    var leaveGrantedIDs: [String] = []
    /// User-edited topics. When set they replace the engine topics.
    var topics: [MoMTopic]?
    var dismissedMentions: [String] = []
    var anyOtherBusiness: String?
    var nextMeetingDate: Date?
    var nextMeetingNote: String?
    var closure: String?
    var signaturePNG: Data?
    var signedByName: String?
    var signedAt: Date?
    var signedPlace: String?
    /// Every signed version, oldest first. Amending signed minutes edits the next version.
    var signedVersions: [MoMSignedVersion] = []

    init() {}

    var isSigned: Bool { signaturePNG != nil && signedAt != nil }

    /// The version being shown: the latest signed one while signed, otherwise the next one being drafted.
    var currentVersionNumber: Int {
        let latest = signedVersions.last?.number ?? 0
        return isSigned ? max(latest, 1) : latest + 1
    }

    /// Stored keys; decoding treats every one as optional so older sidecar files still load.
    private enum CodingKeys: String, CodingKey {
        case version, referenceNumber, venue, chairpersonID, minutesBy, style, inviteeIDs, leaveGrantedIDs
        case topics, dismissedMentions, anyOtherBusiness, nextMeetingDate, nextMeetingNote, closure
        case signaturePNG, signedByName, signedAt, signedPlace, signedVersions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        referenceNumber = try c.decodeIfPresent(String.self, forKey: .referenceNumber)
        venue = try c.decodeIfPresent(String.self, forKey: .venue)
        chairpersonID = try c.decodeIfPresent(String.self, forKey: .chairpersonID)
        minutesBy = try c.decodeIfPresent(String.self, forKey: .minutesBy)
        style = try c.decodeIfPresent(MoMStyle.self, forKey: .style)
        inviteeIDs = try c.decodeIfPresent([String].self, forKey: .inviteeIDs) ?? []
        leaveGrantedIDs = try c.decodeIfPresent([String].self, forKey: .leaveGrantedIDs) ?? []
        topics = try c.decodeIfPresent([MoMTopic].self, forKey: .topics)
        dismissedMentions = try c.decodeIfPresent([String].self, forKey: .dismissedMentions) ?? []
        anyOtherBusiness = try c.decodeIfPresent(String.self, forKey: .anyOtherBusiness)
        nextMeetingDate = try c.decodeIfPresent(Date.self, forKey: .nextMeetingDate)
        nextMeetingNote = try c.decodeIfPresent(String.self, forKey: .nextMeetingNote)
        closure = try c.decodeIfPresent(String.self, forKey: .closure)
        signaturePNG = try c.decodeIfPresent(Data.self, forKey: .signaturePNG)
        signedByName = try c.decodeIfPresent(String.self, forKey: .signedByName)
        signedAt = try c.decodeIfPresent(Date.self, forKey: .signedAt)
        signedPlace = try c.decodeIfPresent(String.self, forKey: .signedPlace)
        signedVersions = try c.decodeIfPresent([MoMSignedVersion].self, forKey: .signedVersions) ?? []
    }
}
