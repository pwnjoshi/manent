import SwiftUI
import SwiftData
import OfflineEngineKit
import UIKit
import EventKit
import UserNotifications

/// Keeps the top-bar edit destination and the profile row on one editor implementation.
struct ProfileEditorView: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        NameAndTitleView(viewModel: viewModel, navigationTitle: "Edit Profile")
    }
}
