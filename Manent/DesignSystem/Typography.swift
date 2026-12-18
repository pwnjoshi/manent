import SwiftUI

/// A text token: the point size and weight at the default text size, and the text style whose
/// Dynamic Type curve it follows. Apply it with `.typography(_:)`.
public struct TypographyStyle {
    public let size: CGFloat
    public let weight: Font.Weight
    public let design: Font.Design
    public let textStyle: Font.TextStyle

    public init(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default,
                relativeTo textStyle: Font.TextStyle) {
        self.size = size
        self.weight = weight
        self.design = design
        self.textStyle = textStyle
    }
}

/// The app's text tokens, from screen titles down to captions; each scales with Dynamic Type.
public enum Typography {
    
    // MARK: - Display & Screen Titles
    public static let title1 = TypographyStyle(size: 28, weight: .bold, relativeTo: .title)
    public static let title2 = TypographyStyle(size: 22, weight: .bold, relativeTo: .title2)
    
    // MARK: - Headers & Cards
    public static let headline = TypographyStyle(size: 17, weight: .semibold, relativeTo: .headline)
    public static let body = TypographyStyle(size: 16, relativeTo: .body)
    public static let callout = TypographyStyle(size: 15, weight: .medium, relativeTo: .callout)
    public static let subheadline = TypographyStyle(size: 14, relativeTo: .subheadline)
    
    // MARK: - Captions & Badges
    public static let footnote = TypographyStyle(size: 13, weight: .medium, relativeTo: .footnote)
    public static let caption = TypographyStyle(size: 12, weight: .semibold, relativeTo: .caption)
    public static let caption2 = TypographyStyle(size: 11, relativeTo: .caption2)
    
    // MARK: - Numeric & Timecodes
    public static let timecode = TypographyStyle(size: 14, weight: .semibold, design: .monospaced, relativeTo: .subheadline)

    /// The text style whose Dynamic Type curve a size follows, for one-off sizes outside the tokens.
    static func textStyle(forPointSize size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<11.5: return .caption2
        case ..<12.5: return .caption
        case ..<13.5: return .footnote
        case ..<15.5: return .subheadline
        case ..<16.5: return .callout
        case ..<17.5: return .body
        case ..<20.5: return .title3
        case ..<24.5: return .title2
        case ..<31: return .title
        default: return .largeTitle
        }
    }
}

/// A system font that keeps its exact size at the default text size and scales with the person's
/// text-size setting along the given text style's curve. `maximumScale` caps growth for text and
/// symbols that sit in fixed-size controls.
struct ScaledSystemFont: ViewModifier {
    @ScaledMetric private var scaledSize: CGFloat
    private let baseSize: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design
    private let maximumScale: CGFloat?

    init(size: CGFloat, weight: Font.Weight, design: Font.Design, relativeTo textStyle: Font.TextStyle,
         maximumScale: CGFloat?) {
        _scaledSize = ScaledMetric(wrappedValue: size, relativeTo: textStyle)
        baseSize = size
        self.weight = weight
        self.design = design
        self.maximumScale = maximumScale
    }

    func body(content: Content) -> some View {
        let size = maximumScale.map { min(scaledSize, baseSize * $0) } ?? scaledSize
        return content.font(.system(size: size, weight: weight, design: design))
    }
}

public extension View {
    /// Applies a design-system text token so it scales with Dynamic Type.
    func typography(_ style: TypographyStyle) -> some View {
        modifier(ScaledSystemFont(size: style.size, weight: style.weight, design: style.design,
                                  relativeTo: style.textStyle, maximumScale: nil))
    }

    /// A one-off system font size (text or SF Symbol) that scales with Dynamic Type.
    /// Without `relativeTo`, it follows the text style nearest to `size`.
    func scaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default,
                    relativeTo textStyle: Font.TextStyle? = nil, maximumScale: CGFloat? = nil) -> some View {
        modifier(ScaledSystemFont(size: size, weight: weight, design: design,
                                  relativeTo: textStyle ?? Typography.textStyle(forPointSize: size),
                                  maximumScale: maximumScale))
    }
}
