import SwiftUI

/// Spacing scale in points, plus the shared corner radii and card shadow.
public enum Spacing {
    /// 2pt - micro gap, badge inner spacing
    public static let xxs: CGFloat = 2
    
    /// 4pt - tight elements, icon spacing
    public static let xs: CGFloat = 4
    
    /// 8pt - compact padding, chip vertical padding
    public static let sm: CGFloat = 8
    
    /// 12pt - standard stack spacing, text field inner padding
    public static let md: CGFloat = 12
    
    /// 16pt - default screen edge margin, card content padding
    public static let lg: CGFloat = 16
    
    /// 24pt - section separation, modal header margin
    public static let xl: CGFloat = 24
    
    // MARK: - Corner Radii
    /// Corner radius scale, from small badges up to sheets and pill capsules.
    public struct Radius {
        /// 6pt - tiny badges and tags
        public static let sm: CGFloat = 6
        
        /// 10pt - standard buttons, input fields
        public static let md: CGFloat = 10
        
        /// 16pt - small inset panels and fields inside sheets
        public static let lg: CGFloat = 16

        /// 20pt - compact cards: settings and minutes-studio blocks, transcript turns, MoM sections
        public static let cardCompact: CGFloat = 20

        /// 22pt - meeting cards, Vidur cards, people and reminder sections
        public static let card: CGFloat = 22

        /// 24pt - grouped list sections, search and action cards, modal sheets, floating containers
        public static let xl: CGFloat = 24

        /// 26pt - meeting record cards, the processing panel, the Vidur composer
        public static let cardLarge: CGFloat = 26
        
        /// 999pt - full pill capsule badges and FABs
        public static let pill: CGFloat = 999
    }
    
    // MARK: - Shadows & Elevation
    /// Named shadows; `card` is the soft shadow under raised cards.
    public struct Elevation {
        public static let card = ShadowConfig(
            color: Color.black.opacity(0.06),
            radius: 8,
            x: 0,
            y: 2
        )
    }
}

/// Colour, blur radius and offset of one shadow; apply it with `.applyShadow(_:)`.
public struct ShadowConfig: Sendable {
    public let color: Color
    public let radius: CGFloat
    public let x: CGFloat
    public let y: CGFloat
    
    public init(color: Color, radius: CGFloat, x: CGFloat, y: CGFloat) {
        self.color = color
        self.radius = radius
        self.x = x
        self.y = y
    }
}

public extension View {
    func applyShadow(_ shadow: ShadowConfig) -> some View {
        self.shadow(color: shadow.color, radius: shadow.radius, x: shadow.x, y: shadow.y)
    }
}
