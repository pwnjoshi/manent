import SwiftUI
import SwiftData

// Shared pieces of the People screens.

/// One person in a meeting: initials avatar, name, "Role · Attendance", a trailing value and a chevron.
/// 60 pt tall; the separator is drawn by the containing card.
struct MeetingPersonRow: View {
    let initials: String
    let colorHex: String
    let name: String
    let detail: String
    var trailing: String? = nil
    /// Accent-coloured trailing text, e.g. "Name" on an unknown voice. Otherwise grey.
    var trailingIsAction = false
    /// Orange trailing text for a problem, e.g. "No email".
    var trailingIsWarning = false
    var showsChevron = true

    var body: some View {
        HStack(spacing: 12) {
            Text(initials)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.7)
                .frame(width: 32, height: 32)
                .background(Color(hex: colorHex), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let trailing {
                Text(trailing)
                    .font(.subheadline)
                    .foregroundStyle(trailingIsAction ? Theme.Colors.manentAccent
                                     : (trailingIsWarning ? Color.orange : Color.secondary))
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// White inset card with 26 pt corners and hairline separators inset to the row text (60 pt).
struct PeopleCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .recordCardBackground()
    }
}

/// Separator between rows of a `PeopleCard`, starting where the row text starts.
struct PeopleRowDivider: View {
    var leading: CGFloat = 60

    var body: some View {
        Divider().padding(.leading, leading)
    }
}

/// 20 pt semibold section title, e.g. "Spoke · 5".
struct PeopleSectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 4)
            .padding(.top, 8)
    }
}

/// A plain text row inside a `PeopleCard`, e.g. "Merge With Another Voice".
struct PeopleActionRow: View {
    let title: String
    var role: ButtonRole? = nil
    var showsChevron = false
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            HStack {
                Text(title)
                    .font(.body)
                    .foregroundStyle(role == .destructive ? Color.red : Color.primary)
                Spacer(minLength: 8)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One playable line of a voice: play button, quote and time.
struct PeopleClipRow: View {
    let sample: MeetingVoiceSample
    let canPlay: Bool
    let isPlaying: Bool
    var caption: String? = nil
    let onToggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                    .font(.footnote)
                    .foregroundStyle(Theme.Colors.manentAccent)
                    .frame(width: 28, height: 28)
                    .background(Theme.Colors.manentAccent.opacity(0.10), in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(!canPlay)
            .accessibilityLabel(isPlaying ? "Stop clip at \(sample.timestampText)" : "Play clip at \(sample.timestampText)")
            VStack(alignment: .leading, spacing: 2) {
                Text("\u{201C}\(sample.text)\u{201D}")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                Text(caption ?? sample.timestampText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }
}

/// Everyone in one meeting, grouped the way the People screen shows them.
@MainActor
struct MeetingPeopleDirectory {
    /// One person in the meeting with their attendance, talk time, line count and role.
    struct Person: Identifiable {
        let speaker: Speaker
        let attendance: MeetingAttendance
        let talkTime: TimeInterval
        let lineCount: Int
        let roleTitle: String
        var id: UUID { speaker.id }

        /// "Member · In person".
        var detail: String { "\(roleTitle) \u{00B7} \(attendance.label)" }

        /// "14 min", or nil when the person did not speak.
        var talkTimeText: String? {
            guard lineCount > 0 else { return nil }
            let minutes = Int((talkTime / 60).rounded())
            return minutes < 1 ? "<1 min" : "\(minutes) min"
        }
    }

    /// Voices nobody has named yet.
    let unknownVoices: [MeetingVoiceRow]
    /// Present and spoke, most talk time first.
    let spoke: [Person]
    /// Present but never spoke.
    let silent: [Person]
    /// Apology, absent or on leave.
    let away: [Person]

    init(meeting: Meeting, record: MeetingRecordData, sidecars: MoMSidecarStore = .shared, studio: MinutesStudioStore = .shared) {
        unknownVoices = MeetingPeopleEditor.voices(in: meeting, record: record).filter { $0.assignedPersonID == nil }
        let chairID = sidecars.sidecar(for: meeting.id).chairpersonID
        let people = meeting.namedAttendees.map { speaker in
            Person(speaker: speaker,
                   attendance: MeetingAttendanceBook.status(of: speaker, in: meeting, record: record,
                                                            sidecars: sidecars, studio: studio),
                   talkTime: MeetingPeopleEditor.talkTime(of: speaker, in: meeting),
                   lineCount: MeetingPeopleEditor.segments(of: speaker, in: meeting).count,
                   roleTitle: Self.roleTitle(for: speaker, chairID: chairID))
        }
        spoke = people.filter { $0.attendance.isPresent && $0.lineCount > 0 }.sorted { $0.talkTime > $1.talkTime }
        silent = people.filter { $0.attendance.isPresent && $0.lineCount == 0 }
        away = people.filter { !$0.attendance.isPresent }
    }

    /// "Chair" for the chairperson, the person's role when set, otherwise "Member".
    static func roleTitle(for speaker: Speaker, chairID: String?) -> String {
        if chairID == speaker.id.uuidString { return "Chair" }
        let role = (speaker.role ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return role.isEmpty ? "Member" : role
    }

    /// Roles offered in the person page's Role menu.
    static let roleChoices = ["Chair", "Member", "Invitee", "Guest", "Secretary"]
}

/// "Speakerphone · 3 lines · 0:42" style line for a voice.
@MainActor
func voiceSummary(_ row: MeetingVoiceRow, in meeting: Meeting) -> String {
    let stats = MeetingVoiceSamples.stats(for: row, in: meeting)
    let lines = row.segmentIDs.count
    return "\(lines == 1 ? "1 line" : "\(lines) lines") \u{00B7} \(Formatters.clock(stats.talkTime))"
}
