import SwiftUI

// Onboarding illustrations for the three carousel pages and the animated pieces they use:
// the meetings waveform card and the "Assigned to Me" actions card with its check badge.
// Coordinates are points on a 402 × 874 page. The canvas is the 402 × 433 band of that page that sits
// between the Skip row (ends at y 107) and the title (starts at y 540).

/// Fixed colors of the onboarding pages and illustrations.
enum OnboardingPalette {
    /// brand/neel #4F46E5
    static let brand = Color(red: 79 / 255, green: 70 / 255, blue: 229 / 255)
    static let inactiveDot = Color(red: 60 / 255, green: 60 / 255, blue: 67 / 255).opacity(0.2)
    static let secondaryText = Color(red: 60 / 255, green: 60 / 255, blue: 67 / 255).opacity(0.6)
    static let halo = Color(red: 238 / 255, green: 238 / 255, blue: 1)
    static let violetGlow = Color(red: 109 / 255, green: 91 / 255, blue: 1)
    static let pinkGlow = Color(red: 1, green: 95 / 255, blue: 162 / 255)
    static let cyanGlow = Color(red: 34 / 255, green: 211 / 255, blue: 238 / 255)
    static let badgeRing = Color(red: 242 / 255, green: 242 / 255, blue: 247 / 255)
    static let recordRed = Color(red: 1, green: 59 / 255, blue: 48 / 255)
    static let skeletonLine = Color(red: 199 / 255, green: 199 / 255, blue: 204 / 255)
    static let chipText = Color(red: 51 / 255, green: 51 / 255, blue: 56 / 255)
    static let chipIcon = Color(red: 0.2, green: 0.6, blue: 0.35)
}

/// Animations for onboarding page changes and for leaving the carousel.
enum OnboardingMotion {
    /// Continue between pages: Smart Animate, ease in and out, 0.45 s.
    static let pageChange = Animation.easeInOut(duration: 0.45)
    /// Get Started to the welcome screen: Smart Animate, ease in and out, 0.5 s.
    static let getStarted = Animation.easeInOut(duration: 0.5)
    /// Skip to the welcome screen: Dissolve, ease out, 0.25 s.
    static let skip = Animation.easeOut(duration: 0.25)
}

/// Halo, ring, glows and the page's illustration. Halo and glows are shared between pages and drift
/// to each page's position and size; the illustration itself cross-fades.
struct OnboardingIllustrationCanvas: View {
    static let size = CGSize(width: 402, height: 433)
    let pageIndex: Int
    let onRecordingCardTap: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(pageIndex: Int, onRecordingCardTap: @escaping () -> Void = {}) {
        self.pageIndex = pageIndex
        self.onRecordingCardTap = onRecordingCardTap
    }

    /// Per-page glow positions and colors and halo / ring sizes, animated between pages.
    private struct Backdrop {
        let glowCenter: CGPoint
        let glowColor: Color
        let secondGlowCenter: CGPoint
        let haloDiameter: CGFloat
        let ringDiameter: CGFloat
    }

    private static let backdrops: [Backdrop] = [
        Backdrop(glowCenter: CGPoint(x: 90, y: 103), glowColor: OnboardingPalette.violetGlow,
                 secondGlowCenter: CGPoint(x: 426, y: 299), haloDiameter: 320, ringDiameter: 380),
        Backdrop(glowCenter: CGPoint(x: 310, y: 83), glowColor: OnboardingPalette.pinkGlow,
                 secondGlowCenter: CGPoint(x: 294, y: 307), haloDiameter: 339.2, ringDiameter: 357.2),
        Backdrop(glowCenter: CGPoint(x: 190, y: 243), glowColor: OnboardingPalette.violetGlow,
                 secondGlowCenter: CGPoint(x: 366, y: 243), haloDiameter: 300.8, ringDiameter: 402.8)
    ]
    private static let artworkCenter = CGPoint(x: 201, y: 203)

    var body: some View {
        let backdrop = Self.backdrops[min(max(pageIndex, 0), Self.backdrops.count - 1)]
        ZStack(alignment: .topLeading) {
            Circle()
                .fill(backdrop.glowColor.opacity(0.28))
                .frame(width: 300, height: 300)
                .blur(radius: 45)
                .position(backdrop.glowCenter)
            Circle()
                .fill(OnboardingPalette.cyanGlow.opacity(0.18))
                .frame(width: 260, height: 260)
                .blur(radius: 45)
                .position(backdrop.secondGlowCenter)
            Circle()
                .fill(OnboardingPalette.halo)
                .frame(width: backdrop.haloDiameter, height: backdrop.haloDiameter)
                .position(Self.artworkCenter)
            Circle()
                .strokeBorder(OnboardingPalette.brand.opacity(0.1), lineWidth: 1.5)
                .frame(width: backdrop.ringDiameter, height: backdrop.ringDiameter)
                .position(Self.artworkCenter)

            artwork
                .id(pageIndex)
                .transition(.opacity)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .animation(reduceMotion ? nil : OnboardingMotion.pageChange, value: pageIndex)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var artwork: some View {
        switch pageIndex {
        case 0:
            // Tapping the waveform card also moves to the second page.
            RecordingWaveformIllustration(animates: !reduceMotion)
                .onTapGesture(perform: onRecordingCardTap)
                .scaleEffect(1.6)
                .position(Self.artworkCenter)
        case 1:
            MinutesDocumentIllustration(animates: !reduceMotion)
                .scaleEffect(2.1)
                .position(x: 62 + 147, y: 56 + 147)
        default:
            VidurConversationIllustration()
        }
    }
}

/// Meetings waveform card, 200 × 150 at 1×. Loops Phase 1 → 2 → 3 → 1;
/// each step waits 0.05 s and then animates for 0.6 s, ease in and out.
private struct RecordingWaveformIllustration: View {
    let animates: Bool
    @State private var phase = 0

    private static let barHeights: [[CGFloat]] = [
        [10, 22, 34, 18, 40, 26, 14, 30, 12],
        [18, 34, 20, 38, 22, 36, 26, 16, 24],
        [26, 14, 38, 28, 16, 30, 40, 20, 34]
    ]
    private static let barOpacities: [Double] = [0.35, 0.43, 0.51, 0.59, 0.68, 0.76, 0.84, 0.92, 1]
    private static let badgeDiameters: [CGFloat] = [36, 40, 36]

    var body: some View {
        let badge = Self.badgeDiameters[phase]
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.white.opacity(0.6))
                .frame(width: 132, height: 92)
                .rotationEffect(.degrees(-6))
                .position(x: 112.447, y: 60.847)
            RoundedRectangle(cornerRadius: 22)
                .fill(Color.white)
                .frame(width: 140, height: 96)
                .shadow(color: .black.opacity(0.1), radius: 11, y: 8)
                .position(x: 100, y: 82)
            ForEach(0..<9, id: \.self) { index in
                RoundedRectangle(cornerRadius: 3)
                    .fill(OnboardingPalette.brand.opacity(Self.barOpacities[index]))
                    .frame(width: 6, height: Self.barHeights[phase][index])
                    .position(x: 52 + CGFloat(index) * 12, y: 82)
            }
            ZStack {
                Circle().fill(OnboardingPalette.badgeRing).frame(width: badge + 8, height: badge + 8)
                Circle().fill(OnboardingPalette.recordRed).frame(width: badge, height: badge)
                Image(systemName: "mic.fill")
                    .scaledFont(size: 17, maximumScale: 1.0)
                    .foregroundStyle(.white)
            }
            .position(x: 164, y: 124)
        }
        .frame(width: 200, height: 150, alignment: .topLeading)
        .contentShape(Rectangle())
        .task(id: animates) {
            phase = 0
            guard animates else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                withAnimation(.easeInOut(duration: 0.6)) { phase = (phase + 1) % 3 }
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            }
        }
    }
}

/// "Assigned to Me" actions card, 140 × 140 at 1×. Phase 1 (no badge) waits 0.4 s, the
/// check pops to Phase 2 (0.35 s ease out) and settles to Phase 3 (0.2 s); the card then floats
/// between Phase 3 and Phase 4, 1.4 s each way with a 1 s rest at Phase 3.
private struct MinutesDocumentIllustration: View {
    let animates: Bool
    @State private var phase = 0

    /// Card position and check badge size, position and opacity for one animation step.
    private struct Phase {
        let cardTop: CGFloat
        let badgeDiameter: CGFloat
        let badgeCenterY: CGFloat
        let badgeOpacity: Double
    }

    private static let phases: [Phase] = [
        Phase(cardTop: 22, badgeDiameter: 1, badgeCenterY: 108, badgeOpacity: 0),
        Phase(cardTop: 20, badgeDiameter: 40, badgeCenterY: 106, badgeOpacity: 1),
        Phase(cardTop: 22, badgeDiameter: 34, badgeCenterY: 108, badgeOpacity: 1),
        Phase(cardTop: 18, badgeDiameter: 36, badgeCenterY: 104, badgeOpacity: 1)
    ]

    var body: some View {
        let current = Self.phases[phase]
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white)
                .frame(width: 72, height: 90)
                .overlay(alignment: .topLeading) { documentLines }
                .shadow(color: .black.opacity(0.1), radius: 9, y: 6)
                .position(x: 66, y: current.cardTop + 45)
            // The badge is drawn at Phase 2 size and scaled, so the glyph scales with it
            // (18 / 15 / 16 pt glyphs on 40 / 34 / 36 pt badges).
            ZStack {
                Circle().fill(OnboardingPalette.badgeRing).frame(width: 46, height: 46)
                Circle().fill(OnboardingPalette.brand).frame(width: 40, height: 40)
                Image(systemName: "checkmark")
                    .scaledFont(size: 18, maximumScale: 1.0)
                    .foregroundStyle(.white)
            }
            .scaleEffect(current.badgeDiameter / 40)
            .opacity(current.badgeOpacity)
            .position(x: 98, y: current.badgeCenterY)
        }
        .frame(width: 140, height: 140, alignment: .topLeading)
        .task(id: animates) {
            guard animates else {
                phase = 2
                return
            }
            phase = 0
            do {
                try await Task.sleep(for: .milliseconds(400))
                withAnimation(.easeOut(duration: 0.35)) { phase = 1 }
                try await Task.sleep(for: .milliseconds(360))
                withAnimation(.easeInOut(duration: 0.2)) { phase = 2 }
                try await Task.sleep(for: .milliseconds(200))
                while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(1000))
                    withAnimation(.easeInOut(duration: 1.4)) { phase = 3 }
                    try await Task.sleep(for: .milliseconds(1410))
                    withAnimation(.easeInOut(duration: 1.4)) { phase = 2 }
                    try await Task.sleep(for: .milliseconds(1400))
                }
            } catch {
                return
            }
        }
    }

    private var documentLines: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3).fill(OnboardingPalette.skeletonLine)
                .frame(width: 30, height: 6).offset(x: 14, y: 16)
            RoundedRectangle(cornerRadius: 3).fill(OnboardingPalette.skeletonLine.opacity(0.7))
                .frame(width: 44, height: 4).offset(x: 14, y: 30)
            RoundedRectangle(cornerRadius: 3).fill(OnboardingPalette.skeletonLine.opacity(0.7))
                .frame(width: 38, height: 4).offset(x: 14, y: 44)
            RoundedRectangle(cornerRadius: 3).fill(OnboardingPalette.skeletonLine.opacity(0.7))
                .frame(width: 26, height: 4).offset(x: 14, y: 58)
        }
    }
}

/// Third-page conversation: question, Vidur's answer and the on-device chip. They have no counterpart
/// on the second page, so they fade in with the page.
private struct VidurConversationIllustration: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            Text("Was the budget approved?")
                .scaledFont(size: 16, maximumScale: 1.2)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(width: 236, alignment: .leading)
                .background(OnboardingPalette.brand, in: RoundedRectangle(cornerRadius: 22))
                .shadow(color: .black.opacity(0.08), radius: 9, y: 6)
                .offset(x: 126, y: 93)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles").scaledFont(size: 12, maximumScale: 1.2)
                    Text("Vidur").scaledFont(size: 13, weight: .semibold, maximumScale: 1.2)
                }
                .foregroundStyle(OnboardingPalette.brand)
                Text("Not yet. It’s waiting for the Finance estimate.")
                    .scaledFont(size: 16, maximumScale: 1.2)
                    .foregroundStyle(.black)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(width: 262, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 22))
            .shadow(color: .black.opacity(0.08), radius: 9, y: 6)
            .offset(x: 40, y: 150)

            HStack(spacing: 6) {
                Image(systemName: "doc.text")
                    .scaledFont(size: 13, maximumScale: 1.2)
                    .foregroundStyle(OnboardingPalette.chipIcon)
                Text("Stays on this iPhone")
                    .scaledFont(size: 13, weight: .semibold, maximumScale: 1.2)
                    .foregroundStyle(OnboardingPalette.chipText)
            }
            .padding(.leading, 12)
            .padding(.trailing, 14)
            .padding(.vertical, 7)
            .background(Color.white, in: Capsule())
            .shadow(color: .black.opacity(0.08), radius: 9, y: 6)
            .offset(x: 113, y: 262)
        }
        .frame(width: OnboardingIllustrationCanvas.size.width,
               height: OnboardingIllustrationCanvas.size.height,
               alignment: .topLeading)
    }
}
