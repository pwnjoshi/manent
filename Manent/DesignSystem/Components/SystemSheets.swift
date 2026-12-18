import SwiftUI
import UIKit
import MessageUI

/// The system share sheet. `onFinish(true)` means the user finished an activity (sent, saved or copied),
/// `false` that they cancelled. `onFinish` is always called on the main actor.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    let onFinish: @MainActor (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        let callback = onFinish
        controller.completionWithItemsHandler = { _, completed, _, _ in
            Task { @MainActor in callback(completed) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension ActivityShareSheet {
    /// Shares the file when there is one, otherwise the text.
    init(text: String, fileURL: URL?, onFinish: @escaping @MainActor (Bool) -> Void) {
        self.init(items: fileURL.map { [$0 as Any] } ?? [text], onFinish: onFinish)
    }
}

/// The system mail composer, filled in with recipients, subject, body and an optional PDF.
/// `onFinish` receives the composer's result on the main actor.
struct MailComposeView: UIViewControllerRepresentable {
    let recipients: [String]
    let subject: String
    let body: String
    var attachment: MinutesShareAttachment? = nil
    let onFinish: @MainActor (MFMailComposeResult, Error?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        controller.setToRecipients(recipients)
        controller.setSubject(subject)
        controller.setMessageBody(body, isHTML: false)
        if let attachment {
            controller.addAttachmentData(attachment.data, mimeType: "application/pdf", fileName: attachment.fileName)
        }
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    /// Mail composer delegate that forwards the result to `onFinish` on the main actor.
    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let onFinish: @MainActor (MFMailComposeResult, Error?) -> Void

        init(onFinish: @escaping @MainActor (MFMailComposeResult, Error?) -> Void) {
            self.onFinish = onFinish
        }

        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            let callback = onFinish
            Task { @MainActor in callback(result, error) }
        }
    }
}
