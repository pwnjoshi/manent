import SwiftUI

/// Onboarding page control: 8 pt dots, 8 pt apart, the current one a 20 pt pill.
/// The dots are matched by position, so a page change slides the pill (0.45 s ease-in-out).
public struct CarouselIndicatorView: View {
    public let totalCount: Int
    public let currentIndex: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(totalCount: Int, currentIndex: Int) {
        self.totalCount = totalCount
        self.currentIndex = currentIndex
    }

    public var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<totalCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: 4)
                    .fill(index == currentIndex ? OnboardingPalette.brand : OnboardingPalette.inactiveDot)
                    .frame(width: index == currentIndex ? 20 : 8, height: 8)
            }
        }
        .animation(reduceMotion ? nil : OnboardingMotion.pageChange, value: currentIndex)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(currentIndex + 1) of \(totalCount)")
    }
}
