import SwiftUI

/// Bold section title on the home screen with an optional "See All" button.
@MainActor
struct HomeSectionHeader: View {
    let title: String
    let showsSeeAll: Bool
    let seeAll: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3.weight(.bold))
            Spacer()
            if showsSeeAll {
                Button("See All", action: seeAll)
                    .font(.body)
                    .foregroundStyle(Theme.Colors.manentAccent)
            }
        }
        .padding(.horizontal, 2)
    }
}

/// Large gradient card for the next scheduled meeting; tapping it opens the meeting.
@MainActor
struct UpNextMeetingCard: View {
    let meeting: Meeting
    let recurrenceText: String?
    let referenceDate: Date
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    Text(eyebrow)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.84))
                        .textCase(.uppercase)
                    Spacer(minLength: 4)
                    if meeting.isFavorite { ImportantBadge(style: .onDark) }
                }
                Text(meeting.title)
                    .font(.title.bold())
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.78)
                Text(timeLine)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2)
                HStack(spacing: 10) {
                    HomeAvatarStack(people: meeting.namedAttendees, lightBorder: true)
                    Text(attendeeSummary)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .layoutPriority(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .accessibilityHidden(true)
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background { UpNextBackground() }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .shadow(color: Theme.Colors.brandIndigo.opacity(0.18), radius: 20, y: 10)
            .importantGlowBorder(meeting.isFavorite, cornerRadius: 28, lineWidth: 3, glowRadius: 14, glowOpacity: 0.5)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Up next, \(meeting.title), \(timeLine)")
        .accessibilityHint("Opens meeting details")
    }

    private var eyebrow: String {
        guard let start = meeting.scheduledStartTime else { return "Up next" }
        let seconds = start.timeIntervalSince(referenceDate)
        if seconds <= 60 { return "Up next · Now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "Up next · In \(minutes) min" }
        if minutes < 24 * 60 {
            let hours = max(1, Int(round(Double(minutes) / 60)))
            return "Up next · In \(hours) \(hours == 1 ? "hr" : "hrs")"
        }
        return "Up next · \(start.formatted(.dateTime.weekday(.abbreviated).day()))"
    }

    private var timeLine: String {
        guard let start = meeting.scheduledStartTime else { return meeting.formattedDate }
        var value = start.formatted(date: .omitted, time: .shortened)
        if meeting.duration > 60 {
            value += " – \(start.addingTimeInterval(meeting.duration).formatted(date: .omitted, time: .shortened))"
        }
        if let recurrenceText { value += " · \(recurrenceText)" }
        return value
    }

    private var attendeeSummary: String {
        let people = meeting.namedAttendees
        guard !people.isEmpty else { return "No people added" }
        let visible = people.prefix(2).map { $0.name.split(separator: " ").first.map(String.init) ?? $0.name }
        let remaining = people.count - visible.count
        if remaining > 0 { return "\(visible.joined(separator: ", ")) and \(remaining) other\(remaining == 1 ? "" : "s")" }
        return visible.joined(separator: " and ")
    }
}

/// Small card for a meeting later this week: date label, important badge and title.
@MainActor
struct WeekMeetingCard: View {
    let meeting: Meeting
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 4) {
                    Text(dateLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                    Spacer(minLength: 0)
                    if meeting.isFavorite { ImportantBadge(iconOnly: true) }
                }
                Text(meeting.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                Spacer(minLength: 2)
                HStack {
                    Text((meeting.scheduledStartTime ?? meeting.createdAt)
                        .formatted(date: .omitted, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Circle()
                        .fill(accentColor)
                        .frame(width: 10, height: 10)
                }
            }
            .padding(16)
            .frame(width: 162, height: 124, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .importantGlowBorder(meeting.isFavorite, cornerRadius: 22, lineWidth: 2.5, glowRadius: 10)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens meeting details")
    }

    private var dateLabel: String {
        (meeting.scheduledStartTime ?? meeting.createdAt)
            .formatted(.dateTime.weekday(.abbreviated).day())
            .uppercased()
    }

    private var accentColor: Color {
        let palette = [Theme.Colors.warmAmber, Theme.Colors.mintGreen]
        let index = meeting.title.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count
        return palette[index]
    }
}

/// One card listing recent meetings, each row with a date tile, title and status line.
@MainActor
struct RecentMeetingsCard: View {
    let meetings: [Meeting]
    let subtitle: (Meeting) -> String?
    let statusColor: (Meeting) -> Color
    let open: (Meeting) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(meetings.enumerated()), id: \.element.id) { index, meeting in
                Button { open(meeting) } label: {
                    HStack(spacing: 14) {
                        HomeDateTile(date: HomeViewModel.recencyDate(for: meeting))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(RecentMeetingPresenter.title(for: meeting))
                                .font(.body)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let subtitle = subtitle(meeting) {
                                Text(subtitle)
                                    .font(.subheadline)
                                    .foregroundStyle(statusColor(meeting))
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                        if meeting.isFavorite { ImportantBadge(iconOnly: true) }
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(minHeight: 68)
                    .contentShape(Rectangle())
                    .importantGlowBorder(meeting.isFavorite, cornerRadius: 16, lineWidth: 1.5, glowRadius: 0, inset: 4)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens meeting")
                if index < meetings.count - 1 {
                    Divider().padding(.leading, 70).padding(.trailing, 16)
                }
            }
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

/// Calendar-style tile: abbreviated month in red above the day number.
struct HomeDateTile: View {
    let date: Date

    var body: some View {
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                .scaledFont(size: 11, weight: .semibold, maximumScale: 1.2)
                .tracking(0.44)
                .foregroundStyle(.red)
            Text(date.formatted(.dateTime.day()))
                .scaledFont(size: 17, weight: .semibold, maximumScale: 1.2)
        }
        .frame(width: 38, height: 42)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
    }
}

/// Up to three overlapping initials avatars plus a "+N" count; `lightBorder` is for gradient backgrounds.
struct HomeAvatarStack: View {
    let people: [Speaker]
    let lightBorder: Bool

    var body: some View {
        HStack(spacing: -7) {
            ForEach(Array(people.prefix(3)), id: \.id) { person in
                Text(person.initials)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color(hex: person.avatarColorHex), in: Circle())
                    .overlay(Circle().stroke(borderColor, lineWidth: 2))
            }
            if people.count > 3 {
                Text("+\(people.count - 3)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color(uiColor: .systemGray), in: Circle())
                    .overlay(Circle().stroke(borderColor, lineWidth: 2))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(people.isEmpty ? "No attendees" : "\(people.count) attendees")
    }

    private var borderColor: Color {
        lightBorder ? Color.white.opacity(0.65) : Color(uiColor: .systemBackground)
    }
}

/// Up Next card surface: MeshGradient on iOS 18+, LinearGradient before that.
struct UpNextBackground: View {
    var body: some View {
        if #available(iOS 18.0, *) {
            MeshGradient(
                width: 3,
                height: 3,
                points: Self.points,
                colors: Self.meshColors
            )
        } else {
            LinearGradient(
                colors: [Color(hex: 0x4338FF), Color(hex: 0x7545ED), Color(hex: 0xC05EC5)],
                startPoint: .bottomLeading,
                endPoint: .topTrailing
            )
        }
    }

    private static let points: [SIMD2<Float>] = [
        SIMD2<Float>(0.0, 0.0), SIMD2<Float>(0.5, 0.0), SIMD2<Float>(1.0, 0.0),
        SIMD2<Float>(0.0, 0.5), SIMD2<Float>(0.55, 0.45), SIMD2<Float>(1.0, 0.5),
        SIMD2<Float>(0.0, 1.0), SIMD2<Float>(0.5, 1.0), SIMD2<Float>(1.0, 1.0)
    ]

    private static let meshColors: [Color] = [
        Color(hex: 0x3B2FE0), Color(hex: 0x5B3FF0), Color(hex: 0x8A4DE8),
        Color(hex: 0x4338FF), Color(hex: 0x7545ED), Color(hex: 0xB654D0),
        Theme.Colors.brandIndigo, Color(hex: 0x7A4BEA), Color(hex: 0xC05EC5)
    ]
}
/// Label of the floating create (+) menu. Pre-iOS 26 it draws its own accent circle;
/// on iOS 26 the system glass prominent style (see `GlassCircleButtonStyle`) draws it.
struct CreateMenuLabel: View {
    var body: some View {
        if usesSystemGlass {
            Image(systemName: "plus")
                .font(.title2.weight(.medium))
                .frame(width: 30, height: 30)
        } else {
            Image(systemName: "plus")
                .scaledFont(size: 25, weight: .medium, maximumScale: 1.3)
                .foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .background(Theme.Colors.manentAccent, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1))
                .shadow(color: Theme.Colors.manentAccent.opacity(0.28), radius: 12, y: 6)
        }
    }

    private var usesSystemGlass: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }
}

/// On iOS 26 gives a floating add button the accent glass-prominent circle; earlier systems are unchanged.
struct GlassCircleButtonStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .tint(Theme.Colors.manentAccent)
        } else {
            content
        }
        #else
        content
        #endif
    }
}
