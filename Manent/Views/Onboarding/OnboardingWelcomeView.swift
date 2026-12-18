import SwiftUI

/// The three onboarding pages. Measurements are for a 402 × 874 screen: Skip at y 74,
/// illustration band y 107–540, title at y 540, page dots at y 708, button at y 750 (16 pt sides,
/// 40 pt above the home indicator area). The illustration band takes the remaining height and
/// scales down on shorter screens.
/// On a page change the halo and glows drift, the dots slide, and the
/// illustration and copy cross-fade. Swipes and Continue both change page.
public struct OnboardingWelcomeView: View {
    @Bindable public var viewModel: OnboardingViewModel
    /// Called with the animation for leaving the carousel, just before the stage changes.
    private let prepareExit: (Animation) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(viewModel: OnboardingViewModel, prepareExit: @escaping (Animation) -> Void = { _ in }) {
        self.viewModel = viewModel
        self.prepareExit = prepareExit
    }

    private var isLastSlide: Bool { viewModel.currentSlideIndex == viewModel.totalSlides - 1 }

    private var slide: OnboardingSlide {
        viewModel.slides[min(max(viewModel.currentSlideIndex, 0), viewModel.slides.count - 1)]
    }

    public var body: some View {
        VStack(spacing: 0) {
            skipRow
            VStack(spacing: 0) {
                illustration
                copy
            }
            .contentShape(Rectangle())
            .gesture(swipe)
            CarouselIndicatorView(totalCount: viewModel.totalSlides, currentIndex: viewModel.currentSlideIndex)
                .padding(.bottom, 34)
            primaryButton
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
        }
        .background(background)
        .environment(\.colorScheme, .light)
    }

    private var background: some View {
        LinearGradient(
            stops: [
                .init(color: Color(red: 238 / 255, green: 238 / 255, blue: 1), location: 0),
                .init(color: Color(red: 247 / 255, green: 247 / 255, blue: 252 / 255), location: 0.55),
                .init(color: .white, location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    private var skipRow: some View {
        HStack {
            Spacer()
            Button {
                prepareExit(OnboardingMotion.skip)
                viewModel.skipCarousel()
            } label: {
                Text("Skip")
                    .scaledFont(size: 17)
                    .foregroundStyle(OnboardingPalette.brand)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isLastSlide ? 0 : 1)
            .disabled(isLastSlide)
            .accessibilityHidden(isLastSlide)
            .animation(reduceMotion ? nil : OnboardingMotion.pageChange, value: isLastSlide)
        }
        .padding(.trailing, 21)
        .padding(.top, 1)
    }

    private var illustration: some View {
        GeometryReader { proxy in
            let canvas = OnboardingIllustrationCanvas.size
            let scale = min(1, proxy.size.width / canvas.width, proxy.size.height / canvas.height)
            OnboardingIllustrationCanvas(pageIndex: viewModel.currentSlideIndex, onRecordingCardTap: { advance() })
                .scaleEffect(scale)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
    }

    private var copy: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 12) {
                Text(slide.title)
                    .scaledFont(size: 30, weight: .bold)
                    .foregroundStyle(.black)
                    .frame(maxWidth: 340)
                    .accessibilityAddTraits(.isHeader)
                Text(slide.subtitle)
                    .scaledFont(size: 17)
                    .foregroundStyle(OnboardingPalette.secondaryText)
                    .frame(maxWidth: 320)
            }
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 16)
            .id(viewModel.currentSlideIndex)
            .transition(.opacity)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 168, alignment: .top)
        .animation(reduceMotion ? nil : OnboardingMotion.pageChange, value: viewModel.currentSlideIndex)
    }

    private var primaryButton: some View {
        Button {
            advance()
        } label: {
            Text(isLastSlide ? "Get Started" : "Continue")
                .scaledFont(size: 17)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(OnboardingPalette.brand, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .onEnded { value in
                let horizontal = value.translation.width
                guard abs(horizontal) > 50, abs(horizontal) > abs(value.translation.height) else { return }
                if horizontal < 0, !isLastSlide {
                    changePage { viewModel.advanceSlide() }
                } else if horizontal > 0 {
                    changePage { viewModel.regressSlide() }
                }
            }
    }

    private func advance() {
        if isLastSlide {
            prepareExit(OnboardingMotion.getStarted)
            viewModel.advanceSlide()
        } else {
            changePage { viewModel.advanceSlide() }
        }
    }

    private func changePage(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : OnboardingMotion.pageChange, change)
    }
}
