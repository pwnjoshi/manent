import SwiftUI
import SwiftData
import OfflineEngineKit
import UIKit
import EventKit
import UserNotifications

/// Organization name and registered details printed on minutes. Same local stores as the
/// Letterhead page; nothing leaves this iPhone.
struct OrganizationDetailsView: View {
    @AppStorage(OrganizationProfileStore.nameKey) private var organizationName = "iOS Center"
    @State private var details = OrganizationProfileStore().load()
    private let detailsStore = OrganizationProfileStore()

    var body: some View {
        Form {
            Section("Organization") {
                TextField("Company Name", text: $organizationName)
                TextField("Registered Address", text: $details.address, axis: .vertical)
            }
            Section("Registration") {
                TextField("CIN", text: $details.cin).textInputAutocapitalization(.characters)
                TextField("GSTIN", text: $details.gstin).textInputAutocapitalization(.characters)
            }
            Section("Contact") {
                TextField("Phone", text: $details.phone).keyboardType(.phonePad)
                TextField("Email", text: $details.email)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
            }
        }
        .navigationTitle("Organization")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: details) { _, value in detailsStore.save(value) }
    }
}
