import SwiftUI

// MARK: - Status Badge
/// Small capsule with an icon and a short status label, coloured by its `Kind`.
public struct StatusBadge: View {
    /// Colour and icon set of the badge.
    public enum Kind {
        case recording
        case processing
        case completed
        case scheduled
        case archived
        /// Grey fill with a plain circle icon.
        case neutral
        /// The given colour on a 15 % tint of itself, with a check mark.
        case custom(Color)

        /// Maps the English status words the badge used to match on; anything else is `.neutral`.
        public init(matching statusText: String) {
            switch statusText.lowercased() {
            case "recording": self = .recording
            case "processing": self = .processing
            case "completed": self = .completed
            case "scheduled": self = .scheduled
            case "archived": self = .archived
            default: self = .neutral
            }
        }
    }

    public let title: String
    public let kind: Kind

    /// Shows `title` as given, styled by `kind`.
    public init(_ title: String, kind: Kind) {
        self.title = title
        self.kind = kind
    }

    /// Older form: picks the style from the English status word and capitalizes it.
    public init(statusText: String, statusColor: Color? = nil) {
        self.init(statusText.capitalized, kind: statusColor.map { Kind.custom($0) } ?? Kind(matching: statusText))
    }

    private var badgeColor: (bg: Color, fg: Color, icon: String) {
        switch kind {
        case .custom(let color):
            return (color.opacity(0.15), color, "checkmark.circle.fill")
        case .recording:
            return (Theme.Colors.coralRedLight, Theme.Colors.coralRed, "record.circle")
        case .processing:
            return (Theme.Colors.liveBlueLight, Theme.Colors.liveBlue, "arrow.triangle.2.circlepath")
        case .completed:
            return (Theme.Colors.mintGreenLight, Theme.Colors.mintGreenDark, "checkmark.circle.fill")
        case .scheduled:
            return (Theme.Colors.warmAmberLight, Theme.Colors.warmAmber, "calendar")
        case .archived:
            return (Color(uiColor: .tertiarySystemFill), Theme.Colors.textSecondary, "archivebox.fill")
        case .neutral:
            return (Color(uiColor: .tertiarySystemFill), Theme.Colors.textSecondary, "circle")
        }
    }

    public var body: some View {
        HStack(spacing: Spacing.xxs) {
            Image(systemName: badgeColor.icon)
                .scaledFont(size: 10, weight: .bold)
            Text(title)
                .typography(Typography.caption)
        }
        .foregroundStyle(badgeColor.fg)
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        .background(badgeColor.bg)
        .clipShape(Capsule())
    }
}
