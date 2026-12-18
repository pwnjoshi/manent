import SwiftUI

/// Small uppercase section label ("SOURCES", "SUGGESTED", "RECENT").
struct VidurSectionLabel: View {
    let title: String
    var body: some View {
        Text(title.uppercased())
            .font(.footnote)
            .foregroundStyle(VidurStyle.secondaryText)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Coloured circle with initials.
struct VidurAvatar: View {
    let name: String
    let colorIndex: Int

    private var initials: String {
        let parts = name.split(separator: " ").filter { !$0.isEmpty }
        let letters = parts.prefix(2).compactMap { $0.first }.map { String($0).uppercased() }
        return letters.joined()
    }

    var body: some View {
        Text(initials)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(VidurStyle.avatarColors[abs(colorIndex) % VidurStyle.avatarColors.count], in: Circle())
            .accessibilityHidden(true)
    }
}

/// Lays out children left to right and wraps to the next line, so chips never scroll sideways or get cut off.
struct VidurFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if x > 0, x + size.width > maxWidth {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            usedWidth = max(usedWidth, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: usedWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// "Vidur is reading your meetings…" with a softly pulsing sparkle. The sparkle holds still under Reduce Motion.
struct VidurTypingIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var label = "Vidur is reading your meetings\u{2026}"
    var font: Font = .subheadline

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(font)
                .foregroundStyle(VidurStyle.accent)
                .symbolEffect(.pulse, isActive: !reduceMotion)
                .accessibilityHidden(true)
            Text(label)
                .font(font)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
