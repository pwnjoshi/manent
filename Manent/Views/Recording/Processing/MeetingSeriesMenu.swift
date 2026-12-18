import SwiftUI
import SwiftData
import OfflineEngineKit
import Darwin
import UserNotifications

/// Menu to put the meeting in an existing series, a new named series, or none.
struct MeetingSeriesMenu: View {
    let meeting: Meeting
    let onError: (String) -> Void
    @Environment(\.modelContext) private var modelContext
    @Query private var meetings: [Meeting]
    @State private var showsNewSeries = false
    @State private var seriesName = ""

    var body: some View {
        Menu {
            ForEach(Set(meetings.compactMap(\.seriesID)).sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
                if let name = meetings.first(where: { $0.seriesID == id })?.seriesName {
                    Button(name) { saveSeries(id: id, name: name) }
                }
            }
            Button("None") { saveSeries(id: nil, name: nil) }
            Button("New Series…", systemImage: "plus") {
                seriesName = ""
                showsNewSeries = true
            }
        } label: {
            HStack(spacing: 6) {
                Text(meeting.seriesName ?? "Add to Series")
                Image(systemName: "chevron.down").font(.caption)
            }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
        }
        .alert("New Series", isPresented: $showsNewSeries) {
            TextField("Series name", text: $seriesName)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                let name = seriesName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { saveSeries(id: UUID(), name: name) }
            }
        }
    }

    private func saveSeries(id: UUID?, name: String?) {
        let previous = (meeting.seriesID, meeting.seriesName)
        meeting.seriesID = id
        meeting.seriesName = name
        do { try modelContext.save() }
        catch {
            meeting.seriesID = previous.0
            meeting.seriesName = previous.1
            onError(error.localizedDescription)
        }
    }
}
