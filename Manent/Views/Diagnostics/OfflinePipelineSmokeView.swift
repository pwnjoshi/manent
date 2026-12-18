import SwiftUI
import SwiftData
import OfflineEngineKit
import Darwin
import UserNotifications

/// USB-triggered synthetic integration check. Uses a separate in-memory store;
/// never selects, reads, or exports a user's recording or meeting content.
@MainActor
struct OfflinePipelineSmokeView: View {
    @Environment(\.appEnvironment) private var services
    @Environment(\.scenePhase) private var scenePhase
    @State private var status = "Synthetic offline pipeline check"
    @State private var operation: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 16) {
            Text("Synthetic integration test").font(.title2)
            Text(status)
            Text("Keep Manent open. This uses a public test clip and does not change your saved meetings.")
                .font(.footnote).foregroundStyle(.secondary)
        }.padding()
        .onAppear {
            guard operation == nil else { return }
            UIApplication.shared.isIdleTimerDisabled = true
            operation = Task { @MainActor in
                defer { UIApplication.shared.isIdleTimerDisabled = false }
                let id = UUID()
                do {
                    guard let audio = OfflineBenchmarkRunner.syntheticAudioURL else {
                        throw OfflineError.unavailable("Synthetic audio is unavailable.")
                    }
                    let container = try ModelContainerFactory.createInMemoryContainer()
                    let context = container.mainContext
                    let meeting = Meeting(id: id, title: "Synthetic pipeline check", status: .processing, audioFileURL: audio)
                    context.insert(meeting)
                    try context.save()
                    let vm = ProcessingPipelineViewModel(meeting: meeting, modelContext: context)
                    vm.onOfflineStageChanged = { stage in
                        status = "Running: \(stage.rawValue)"
                        print("MANENT_PIPELINE stage \(stage.rawValue)"); fflush(stdout)
                    }
                    try vm.prepareForProduction(context: context, services: services)
                    guard try await vm.missingOfflineModels().isEmpty else {
                        throw OfflineError.unavailable("Download the required models in meeting setup first.")
                    }
                    print("MANENT_PIPELINE running"); fflush(stdout)
                    try await vm.startPipeline()
                    let analysis = meeting.offlineAnalysis
                    let transcript = meeting.transcriptSegments.map(\.text).joined(separator: " ").lowercased()
                    let hasExpectedWords = transcript.contains("send") && transcript.contains("estimate") && transcript.contains("tomorrow")
                    print("MANENT_PIPELINE result transcript=\(meeting.transcriptSegments.count) decoded=\(analysis != nil) generated_tasks=\(analysis?.analysis.flatMap(\.tasks).count ?? 0) pending=\(meeting.pendingTaskSuggestions.count) active=\(meeting.actionItems.count) expected_words=\(hasExpectedWords)")
                    fflush(stdout)
                    // The clip is the public synthetic fixture, never user content,
                    // so its derived text may be printed to diagnose a failed check.
                    let reducedResults = analysis?.analysis ?? []
                    for (index, task) in reducedResults.flatMap(\.tasks).enumerated() {
                        print("MANENT_PIPELINE task index=\(index) title=\(String(reflecting: task.title)) owner=\(task.owner ?? "nil") deadline=\(task.deadlineText ?? "nil") evidence=\(task.evidence.count)")
                    }
                    for (index, suggestion) in meeting.pendingTaskSuggestions.enumerated() {
                        print("MANENT_PIPELINE pending index=\(index) title=\(String(reflecting: suggestion.task.title)) owner=\(suggestion.task.owner ?? "nil") deadline=\(suggestion.task.deadlineText ?? "nil")")
                    }
                    print("MANENT_PIPELINE minutes decisions=\(reducedResults.flatMap(\.decisions).count) open_issues=\(reducedResults.flatMap(\.openIssues).count) discussion=\(reducedResults.flatMap(\.discussion).count)")
                    for (index, issue) in reducedResults.flatMap(\.openIssues).enumerated() {
                        print("MANENT_PIPELINE open_issue index=\(index) text=\(String(reflecting: issue.text))")
                    }
                    for (index, decision) in reducedResults.flatMap(\.decisions).enumerated() {
                        print("MANENT_PIPELINE decision index=\(index) text=\(String(reflecting: decision.text))")
                    }
                    print("MANENT_PIPELINE transcript_text=\(String(reflecting: String(transcript.prefix(400))))")
                    fflush(stdout)
                    let suggestions = meeting.pendingTaskSuggestions
                    guard vm.pipelineStatus == .completed, !meeting.transcriptSegments.isEmpty,
                          meeting.summary != nil, meeting.actionItems.isEmpty, hasExpectedWords,
                          suggestions.count == 1, let suggestion = suggestions.first,
                          suggestion.task.owner == "Rahul",
                          suggestion.task.deadlineText?.lowercased() == "tomorrow",
                          !suggestion.task.evidence.isEmpty else {
                        throw OfflineError.unavailable("Synthetic processing did not produce the expected grounded transcript, minutes, and explicit action.")
                    }
                    for _ in 0..<2 {
                        try meeting.reviewTask(suggestion, title: suggestion.task.title,
                            owner: suggestion.task.owner ?? "", category: suggestion.task.category,
                            priority: suggestion.task.priority ?? "", dueDate: nil, accept: true, context: context)
                    }
                    let freshContext = ModelContext(container)
                    let saved = try freshContext.fetch(FetchDescriptor<Meeting>()).first
                    print("MANENT_PIPELINE review saved_tasks=\(saved?.actionItems.count ?? 0)")
                    fflush(stdout)
                    guard saved?.actionItems.count == 1,
                          saved?.actionItems.first?.sourceEvidence?.isEmpty == false else {
                        throw OfflineError.unavailable("Synthetic task review persistence check failed.")
                    }
                    status = "Completed: transcription, speakers, grounded minutes, task review, and saved-task reload."
                    print("MANENT_PIPELINE completed transcript=\(meeting.transcriptSegments.count) accepted=1 duplicate=0")
                    fflush(stdout)
                } catch is CancellationError {
                    status = "Paused. Restart the synthetic check while Manent stays open."
                    print("MANENT_PIPELINE cancelled"); fflush(stdout)
                } catch {
                    status = error.localizedDescription
                    if case OfflineError.memoryBudget(let required, let available) = error {
                        print("MANENT_PIPELINE failed memory_required=\(required) memory_available=\(available)")
                    } else {
                        print("MANENT_PIPELINE failed type=\(String(reflecting: type(of: error)))")
                    }
                    fflush(stdout)
                }
                try? await services.pipeline.removeCheckpoint(meetingID: id)
            }
        }
        .onDisappear { operation?.cancel(); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { operation?.cancel() }
        }
    }
}
