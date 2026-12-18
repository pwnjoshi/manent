import SwiftUI

/// White initials on a filled circle: the shared avatar for people, recipients and profiles.
struct InitialsAvatar: View {
    /// How the initials are sized.
    enum Lettering {
        /// A fraction of the circle's diameter, scaling with Dynamic Type up to 1.2x.
        case proportional(CGFloat, weight: Font.Weight)
        /// A fixed point size, scaling with Dynamic Type up to 1.2x.
        case points(CGFloat, weight: Font.Weight)
        /// A text-style font that scales freely with Dynamic Type.
        case font(Font)
    }

    let initials: String
    let fill: Color
    var size: CGFloat = 32
    var lettering: Lettering = .proportional(0.36, weight: .bold)
    /// Lets long initials shrink to fit the circle.
    var minimumScaleFactor: CGFloat = 1
    /// Avatars beside a visible name are hidden from VoiceOver so the name is not read twice.
    var hidesFromAccessibility = true

    var body: some View {
        letters
            .foregroundStyle(.white)
            .minimumScaleFactor(minimumScaleFactor)
            .frame(width: size, height: size)
            .background(fill, in: Circle())
            .accessibilityHidden(hidesFromAccessibility)
    }

    @ViewBuilder
    private var letters: some View {
        switch lettering {
        case let .proportional(ratio, weight):
            Text(initials).scaledFont(size: size * ratio, weight: weight, maximumScale: 1.2)
        case let .points(points, weight):
            Text(initials).scaledFont(size: points, weight: weight, maximumScale: 1.2)
        case let .font(font):
            Text(initials).font(font)
        }
    }
}

extension InitialsAvatar {
    /// Avatar filled with a `#RRGGBB` colour string, as stored on speakers and recipients.
    init(initials: String, colorHex: String, size: CGFloat = 32,
         lettering: Lettering = .proportional(0.36, weight: .bold),
         minimumScaleFactor: CGFloat = 1, hidesFromAccessibility: Bool = true) {
        self.init(initials: initials, fill: Color(hex: colorHex), size: size, lettering: lettering,
                  minimumScaleFactor: minimumScaleFactor, hidesFromAccessibility: hidesFromAccessibility)
    }
}
