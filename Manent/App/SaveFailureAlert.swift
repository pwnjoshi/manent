import Foundation
import UIKit

/// Presents the save-failure alert above whatever is on screen, sheets included.
@MainActor
enum SaveFailureAlert {
    private static var lastPresented: Date?

    static func present() {
        // A burst of failed saves shows one alert, not a stack of them.
        if let lastPresented, Date().timeIntervalSince(lastPresented) < 30 { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }),
              var top = scene.windows.first(where: \.isKeyWindow)?.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        guard !(top is UIAlertController) else { return }
        let alert = UIAlertController(
            title: String(localized: "Couldn’t save your change"),
            message: String(localized: "Your change is still on screen and will be saved with your next edit. If this keeps happening, free up some storage on your iPhone."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        top.present(alert, animated: true)
        lastPresented = Date()
    }
}
