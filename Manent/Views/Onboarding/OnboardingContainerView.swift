import SwiftUI

/// Stage coordinator hosting welcome carousel, profile setup, and permissions primer
public struct OnboardingContainerView: View {
    @Environment(AppState.self) private var appState
    @State private var viewModel: OnboardingViewModel
    /// Stage shown before the latest change; read while rendering the new stage to pick its transition.
    @State private var previousStage: OnboardingStage = .carousel
    /// How the carousel is left: Skip dissolves, Get Started animates the shared elements.
    @State private var carouselExitAnimation: Animation = OnboardingMotion.getStarted
    
    public init(permissionsService: PermissionsServiceProtocol = SystemPermissionsService()) {
        _viewModel = State(initialValue: OnboardingViewModel(permissionsService: permissionsService))
    }
    
    public var body: some View {
        Group {
            switch viewModel.currentStage {
            case .carousel:
                OnboardingWelcomeView(viewModel: viewModel) { animation in
                    carouselExitAnimation = animation
                }
                .transition(.opacity)
            case .verifyEmail:
                WelcomeAndSignInView(viewModel: viewModel)
                    .transition(previousStage == .carousel ? AnyTransition.opacity : AnyTransition.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    ))
            case .profileSetup:
                ProfileSetupView(viewModel: viewModel)
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    ))
            case .permissionsPrimer:
                PermissionsPrimerView(viewModel: viewModel)
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .opacity
                    ))
            }
        }
        .animation(stageAnimation, value: viewModel.currentStage)
        .onChange(of: viewModel.currentStage) { _, stage in
            previousStage = stage
        }
        .onAppear {
            viewModel.onCompletion = { profile in
                if let data = try? JSONEncoder().encode(profile) {
                    UserDefaults.standard.set(data, forKey: PersistenceKeys.userProfile)
                }
                appState.completeOnboarding()
            }
        }
        .onChange(of: viewModel.isOnboardingCompleted) { _, completed in
            if completed {
                appState.completeOnboarding()
            }
        }
    }
}

private extension OnboardingContainerView {
    var stageAnimation: Animation {
        previousStage == .carousel && viewModel.currentStage != .carousel
            ? carouselExitAnimation
            : .spring(response: 0.45, dampingFraction: 0.82)
    }
}

#if DEBUG
#Preview {
    OnboardingContainerView(permissionsService: MockPermissionsService())
        .environment(AppState())
}
#endif
