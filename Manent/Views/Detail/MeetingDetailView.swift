import SwiftUI
import SwiftData
import UIKit
import OfflineEngineKit

/// Canonical meeting record: Minutes / Actions / Decisions, People, sharing and the meeting options menu.
/// Supporting views live in `Views/Detail/Record/`.
@MainActor
public struct MeetingDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(NavigationRouter.self) private var router
    @Environment(SettingsViewModel.self) private var settings
    @State public var viewModel: MeetingDetailViewModel
    @Environment(\.appEnvironment) private var services
    private var recordStore: MeetingRecordStore { services.records }
    private var reviewStore: ReviewStateStore { services.reviewStates }

    @State private var showRenameAlert: Bool = false
    @State private var renameText: String = ""
    @State private var showExportSheet: Bool = false
    @State private var startSharing = false
    @State private var showKeepPrivate = false
    @State private var showAskAISheet: Bool = false
    @State private var showReprocessConfirmation = false
    @State private var isReprocessing = false
    @State private var showReprocessSuccess = false
    @State private var showDeleteConfirmation = false
    @State private var actionError: String?
    @State private var showPeople = false
    @State private var showCorrection = false
    /// Set by Send Correction; the Send sheet opens once the correction sheet has finished closing.
    @State private var shareAfterCorrection = false
    @State private var showsMoMEditor = false
    @State private var followUpDraft: MeetingSetupViewModel?
    @State private var showFollowUp = false
    @State private var recordSection: RecordSection = .minutes
    @State private var transcriptRoute: TranscriptRoute?
    @State private var showsStudio = false
    @State private var showsApproval = false
    @State private var showsSeriesComparison = false
    @State private var showsSharedMinutes = false
    @State private var showsReviewChecklist = false
    @State private var externalShare: MinutesShareRequest?
    @State private var showsPDFPreview = false
    @State private var showsSavedMinutesEditor = false
    @State private var showKeepDraft = false
    @State private var showDetails = false
    @State private var showsMoM = false
    @State private var showNameSpeakers = false
    /// Presentations waiting for the sheet or page in front of them to finish closing.
    @State private var opensSavedMinutesEditorAfterMoMEditor = false
    @State private var sharesAfterLeavingFormalMinutes = false
    @State private var externalShareAfterExportSheet: MinutesShareRequest?
    @Query(sort: \Meeting.createdAt) private var allMeetings: [Meeting]

    public init(viewModel: MeetingDetailViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    private var hasMinutes: Bool { viewModel.summary != nil }

    private var lifecycleResolution: MeetingLifecycleResolution? {
        guard let meeting = viewModel.meeting else { return nil }
        let state = try? reviewStore.record(for: meeting.id)
        return MeetingLifecycleResolver.resolve(meeting: meeting, reviewState: state, records: services.records)
    }

    private var recordStatus: MeetingRecordStatus {
        guard let meeting = viewModel.meeting else { return .draft }
        let record = recordStore.record(for: meeting.id)
        if !record.shares.isEmpty {
            return record.changesSinceShare.isEmpty ? .shared(people: Self.sharedPeopleCount(record)) : .editedSinceShared
        }
        if record.keptPrivate { return .keptPrivate }
        return lifecycleResolution?.state == .finalized ? .finalized : .draft
    }

    private var isShared: Bool {
        guard let id = viewModel.meeting?.id else { return false }
        return !recordStore.record(for: id).shares.isEmpty
    }

    private var isFinalized: Bool { lifecycleResolution?.state == .finalized }

    /// Draft minutes opened while later minutes passes still run.
    private var isImprovingMinutes: Bool {
        guard let meeting = viewModel.meeting, DraftMinutesState.isImproving(meeting) else { return false }
        return MinutesReprocessing.shared.contains(meeting.id)
            || services.continuedRun.isRunning(meetingID: meeting.id)
            || OfflineAnalysisBackgroundScheduler.isRunning(meetingID: meeting.id)
    }

    /// Distinct people the user addressed across every Mail hand-off. Share-sheet hand-offs name no one.
    private static func sharedPeopleCount(_ record: MeetingRecordData) -> Int {
        var keys = Set<String>()
        for entry in record.shares {
            for recipient in entry.recipients { keys.insert((recipient.email ?? recipient.name).lowercased()) }
        }
        return keys.count
    }

    private var keptPrivate: Bool {
        guard let id = viewModel.meeting?.id else { return false }
        return recordStore.record(for: id).keptPrivate
    }

    /// People changes made since the minutes were shared.
    private var correctionCount: Int {
        guard let id = viewModel.meeting?.id else { return 0 }
        let record = recordStore.record(for: id)
        return record.shares.isEmpty ? 0 : record.changesSinceShare.count
    }

    private var outdatedRecipientCount: Int {
        guard let id = viewModel.meeting?.id else { return 0 }
        return Self.sharedPeopleCount(recordStore.record(for: id))
    }

    /// Shared text with the "Corrected minutes" preface when people changed since the last share.
    private func correctedText(_ body: String) -> String {
        guard let id = viewModel.meeting?.id else { return body }
        return MinutesCorrection.apply(to: body, record: recordStore.record(for: id))
    }

    private var unnamedVoiceCount: Int {
        guard let meeting = viewModel.meeting else { return 0 }
        return MeetingPeopleEditor.voices(in: meeting, record: recordStore.record(for: meeting.id))
            .filter { $0.assignedPersonID == nil }.count
    }
    /// The record page with the navigation destinations and alerts of the meeting-record actions.
    private var recordPage: some View {
        recordContent
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .tint(Theme.Colors.manentAccent)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showsMoM) {
            if let meeting = viewModel.meeting {
                MoMDocumentScreen(
                    meeting: meeting,
                    viewModel: viewModel,
                    isFinalized: isFinalized,
                    userName: settings.userProfile?.name,
                    onRename: {
                        renameText = viewModel.headerTitle
                        showRenameAlert = true
                    },
                    onEdit: { showsMoMEditor = true },
                    onOpenMeeting: { id in router.navigate(to: .meetingDetail(id: id), in: .home) },
                    onScheduleNext: { beginFollowUp(for: meeting) },
                    onOpenStudio: { showsStudio = true }
                )
                .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
                .onDisappear {
                    // Runs once the pop to the record page has finished, so the share sheet opens over it.
                    guard sharesAfterLeavingFormalMinutes else { return }
                    sharesAfterLeavingFormalMinutes = false
                    startSharing = true
                }
                .navigationTitle("Formal Minutes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Share", systemImage: "square.and.arrow.up") { shareFromFormalMinutes() }
                            .labelStyle(.iconOnly)
                    }
                }
            }
        }
        .alert("Keep Minutes Private?", isPresented: $showKeepPrivate) {
            Button("Cancel", role: .cancel) {}
            Button("Keep Private") { keepMinutesPrivate() }
        } message: {
            Text("The finalized record stays on this iPhone. No minutes or task notifications will be sent.")
        }
        .alert("Continue Without Sharing?", isPresented: $showKeepDraft) {
            Button("Review and Finalize") { showsReviewChecklist = true }
            Button("Keep as Draft") { keepMinutesPrivate() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("No minutes or task notifications will be sent. Review and finalize the minutes first, or keep them on this iPhone as a draft.")
        }
        .sheet(isPresented: $showDetails) {
            if let meeting = viewModel.meeting {
                MeetingDetailsSheet(meeting: meeting)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showNameSpeakers) {
            if let meeting = viewModel.meeting {
                NameSpeakersView(meeting: meeting)
                    .presentationDragIndicator(.visible)
            }
        }
    }

    public var body: some View {
        recordWithSheets
        .task {
            viewModel.prepareAudio()
            while !Task.isCancelled {
                viewModel.refreshPlaybackPosition()
                do { try await Task.sleep(for: .milliseconds(200)) } catch { break }
            }
        }
        .onDisappear { viewModel.stopPlayback() }
        .modifier(ReprocessMinutesFeedback(
            isReprocessing: isReprocessing,
            showConfirmation: $showReprocessConfirmation,
            showSuccess: $showReprocessSuccess,
            onConfirm: reprocessMinutes
        ))
        .alert("Delete meeting?", isPresented: $showDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                Task { @MainActor in
                    do { try await viewModel.deleteMeeting(); dismiss() }
                    catch { actionError = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This deletes the meeting, transcript, notes, and action items.") }
        .recordErrorAlert("Unable to complete action", message: $actionError)
    }

    /// The record page plus every screen it pushes or covers.
    private var recordWithDestinations: some View {
        recordPage
        .navigationDestination(isPresented: $showsReviewChecklist) {
            if let meeting = viewModel.meeting { MinutesReviewChecklistView(meeting: meeting) }
        }
        .fullScreenCover(item: $transcriptRoute) { route in
            MeetingTranscriptScreen(meetingId: route.id)
        }
        .navigationDestination(isPresented: $showsPDFPreview) {
            if let document = momDocument() {
                MoMPDFPreviewView(document: document) { url in
                    startExternalShare(url, text: document.plainText)
                }
            }
        }
        .navigationDestination(isPresented: $showsStudio) {
            if let meeting = viewModel.meeting { MinutesStudioView(meeting: meeting, services: services) }
        }
        .navigationDestination(isPresented: $showsApproval) {
            if let meeting = viewModel.meeting { MinutesApprovalView(meeting: meeting) }
        }
        .navigationDestination(isPresented: $showsSeriesComparison) {
            if let meeting = viewModel.meeting, let seriesID = meeting.seriesID {
                SeriesComparisonView(seriesID: seriesID, seriesName: meeting.seriesName ?? meeting.title)
            }
        }
        .navigationDestination(isPresented: $showsSharedMinutes) {
            if let meeting = viewModel.meeting { OpenSharedMinutesView(meetingID: meeting.id) }
        }
    }

    /// Hides the tab bar and adds the bottom bar and the Vidur, Share and More buttons.
    private var recordWithChrome: some View {
        recordWithDestinations
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom) { bottomBar }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Vidur", systemImage: "sparkles") { showAskAISheet = true }
                    .labelStyle(.iconOnly)
            }
            if hasMinutes {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Share", systemImage: "square.and.arrow.up") { requestShare() }
                        .labelStyle(.iconOnly)
                }
            }
            ToolbarItem(placement: .topBarTrailing) { optionsMenu }
        }
    }

    /// Sharing, correction, people, minutes editors, follow-up scheduling, export, Vidur and rename.
    private var recordWithSheets: some View {
        recordWithChrome
        .modifier(MinutesShareFlowModifier(
            meeting: viewModel.meeting,
            viewModel: viewModel,
            userName: settings.userProfile?.name,
            isStarting: $startSharing,
            externalRequest: $externalShare,
            onBackToMeetings: { router.popToRoot(on: .home) },
            onError: { actionError = $0 },
            shareText: { correctedText(viewModel.exportPlainText()) },
            formalText: { correctedText(momDocument()?.plainText ?? viewModel.exportPlainText()) },
            formalPDF: {
                guard let document = momDocument() else { throw MinutesShareFormatError.unavailable }
                return try MoMPDFRenderer.writeTemporaryPDF(document: document, letterhead: nil,
                                                            logo: UIImage(named: "ManentLogo"))
            }
        ))
        .sheet(isPresented: $showCorrection, onDismiss: {
            guard shareAfterCorrection else { return }
            shareAfterCorrection = false
            startSharing = true
        }) {
            if let meeting = viewModel.meeting {
                MinutesCorrectionSheet(meeting: meeting, userName: settings.userProfile?.name) { shareAfterCorrection = true }
            }
        }
        .navigationDestination(isPresented: $showPeople) {
            if let meeting = viewModel.meeting {
                MeetingPeopleScreen(meeting: meeting)
                    .onAppear { viewModel.stopPlayback() }
            }
        }
        .sheet(isPresented: $showsMoMEditor, onDismiss: {
            guard opensSavedMinutesEditorAfterMoMEditor else { return }
            opensSavedMinutesEditorAfterMoMEditor = false
            showsSavedMinutesEditor = true
        }) {
            if let meeting = viewModel.meeting, let document = momDocument() {
                MoMEditMinutesSheet(meeting: meeting, document: document) {
                    // The sheet dismisses itself; the saved-minutes editor opens from onDismiss.
                    opensSavedMinutesEditorAfterMoMEditor = true
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showsSavedMinutesEditor) {
            if let summary = viewModel.summary, let meeting = viewModel.meeting {
                EditSavedMinutesSheet(meeting: meeting, summary: summary)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showFollowUp, onDismiss: { followUpDraft = nil }) {
            if let followUpDraft {
                ScheduleMeetingView(viewModel: followUpDraft)
                    .presentationDragIndicator(.visible)
            }
        }
        .modifier(MeetingDetailSheetsModifier(
            viewModel: viewModel,
            showExportSheet: $showExportSheet,
            showAskAISheet: $showAskAISheet,
            showRenameAlert: $showRenameAlert,
            renameText: $renameText,
            onRenameError: { actionError = $0.localizedDescription },
            onShareFile: { url in
                externalShareAfterExportSheet = MinutesShareRequest(fileURL: url, text: viewModel.exportPlainText())
                showExportSheet = false
            },
            onExportSheetDismissed: {
                guard let request = externalShareAfterExportSheet else { return }
                externalShareAfterExportSheet = nil
                externalShare = request
            }
        ))
    }


    // MARK: - Meeting options

    /// The More menu: details, transcript, edit, formal minutes, then delete.
    private var optionsMenu: some View {
        Menu {
            Button("Meeting Details", systemImage: "info.circle") { showDetails = true }
            Button("Show Transcript", systemImage: "doc.text") { openTranscript() }
            if viewModel.meeting?.status == .completed {
                Button("Reprocess Minutes", systemImage: "arrow.clockwise") { showReprocessConfirmation = true }
                    .disabled(!viewModel.transcriptSegments.contains {
                        !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    })
            }
            if hasMinutes {
                Button("Edit Minutes", systemImage: "pencil") { showsSavedMinutesEditor = true }
                Button("Formal Minutes (MoM)", systemImage: "doc.richtext") { showsMoM = true }
                if !isFinalized {
                    Button("Review and Finalize", systemImage: "checkmark.seal") { showsReviewChecklist = true }
                }
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Change Format", systemImage: "list.bullet") { showsStudio = true }
                    Button("Preview PDF", systemImage: "doc.richtext") { showsPDFPreview = true }
                    Button("Export Minutes", systemImage: "square.and.arrow.up.on.square") { showExportSheet = true }
                    Button("Submit for Approval", systemImage: "person.badge.shield.checkmark") { showsApproval = true }
                    if viewModel.meeting?.seriesID != nil {
                        Button("Compare Series", systemImage: "chart.line.uptrend.xyaxis") { showsSeriesComparison = true }
                    }
                    if isShared {
                        Button("Shared Minutes", systemImage: "paperplane") { showsSharedMinutes = true }
                    }
                }
            }
            Divider()
            Button("Delete Meeting", systemImage: "trash", role: .destructive) { showDeleteConfirmation = true }
        } label: {
            Label("More", systemImage: "ellipsis").labelStyle(.iconOnly)
        }
        .accessibilityLabel("More")
    }

    /// Meeting whose transcript is shown in the full-screen cover.
    private struct TranscriptRoute: Identifiable {
        let id: UUID
    }

    private func openTranscript() {
        guard let id = viewModel.meeting?.id else { return }
        viewModel.stopPlayback()
        transcriptRoute = TranscriptRoute(id: id)
    }

    private func reprocessMinutes() {
        guard !isReprocessing, let id = viewModel.meeting?.id else { return }
        isReprocessing = true
        Task { @MainActor in
            defer { isReprocessing = false }
            do {
                try await services.analysisCoordinator(context: modelContext).reprocessMinutes(meetingID: id, model: VidurModel.selected)
                showReprocessSuccess = true
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    /// Every Share entry point (footer, toolbar, PDF preview, Export) opens the recipients sheet over the meeting record.
    private func requestShare() {
        startSharing = true
    }

    /// Share from the formal minutes page: go back to the record first so the sheet opens over it.
    private func shareFromFormalMinutes() {
        sharesAfterLeavingFormalMinutes = true
        showsMoM = false
    }

    private func startExternalShare(_ url: URL, text: String) {
        externalShare = MinutesShareRequest(fileURL: url, text: text)
    }

    private func momDocument() -> MoMDocumentModel? {
        guard let meeting = viewModel.meeting else { return nil }
        return MoMDocumentBuilder.current(meeting: meeting, allMeetings: allMeetings,
                                          userName: settings.userProfile?.name,
                                          isFinalized: isFinalized, store: services.momSidecars,
                                          records: services.records, studio: services.minutesStudio)
    }

    private func beginFollowUp(for meeting: Meeting) {
        followUpDraft = MinutesFollowUpDraft.make(from: meeting, modelContext: modelContext, services: services)
        showFollowUp = true
    }

    private func keepMinutesPrivate() {
        guard let meeting = viewModel.meeting else { return }
        do {
            try recordStore.update(meeting.id) {
                $0.keptPrivate = true
                $0.keptPrivateAt = Date()
            }
            dismiss()
        } catch {
            actionError = error.localizedDescription
        }
    }

    // MARK: - Content

    /// Pinned footer: Share Minutes and Continue Without Sharing, or the delivery row once shared.
    @ViewBuilder
    private var bottomBar: some View {
        if viewModel.meeting != nil, hasMinutes {
            VStack(spacing: 6) {
                if isShared, let id = viewModel.meeting?.id {
                    let record = recordStore.record(for: id)
                    let people = Self.sharedPeopleCount(record)
                    Button { showsSharedMinutes = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Theme.Colors.recordGreen)
                                .accessibilityHidden(true)
                            Text(people == 0 ? "Minutes shared" : (people == 1 ? "Shared with 1 person" : "Shared with \(people) people"))
                                .foregroundStyle(.primary)
                            Text("\u{00B7}").foregroundStyle(.secondary)
                            Text("View delivery").foregroundStyle(Theme.Colors.manentAccent)
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(people == 0 ? "Minutes shared. View delivery" : "Shared with \(people). View delivery")
                } else {
                    Button { requestShare() } label: {
                        Text("Share Minutes").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(.white)
                            .background(Theme.Colors.manentAccent, in: Capsule())
                    }
                    if !keptPrivate {
                        Button("Continue Without Sharing") {
                            if isFinalized { showKeepPrivate = true } else { showKeepDraft = true }
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.Colors.manentAccent)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .background(.regularMaterial)
        }
    }

    private var recordContent: some View {
        let content = viewModel.minutesContent
        let suggestionCount = content?.suggestions.count ?? 0
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MeetingRecordHeader(
                    viewModel: viewModel,
                    section: $recordSection,
                    status: recordStatus,
                    pendingReviewCount: recordSection == .actions ? 0 : suggestionCount,
                    actionCount: (content?.actions.count ?? 0) + suggestionCount,
                    decisionCount: content?.decisions.count ?? 0,
                    unnamedVoiceCount: unnamedVoiceCount,
                    correctionCount: correctionCount,
                    outdatedRecipientCount: outdatedRecipientCount,
                    onSendCorrection: { showCorrection = true },
                    onRename: {
                        renameText = viewModel.headerTitle
                        showRenameAlert = true
                    },
                    onOpenPeople: { showPeople = true },
                    onNameVoices: { showNameSpeakers = true },
                    onReview: { recordSection = .actions },
                    onError: { actionError = $0 }
                )
                if isImprovingMinutes {
                    ImprovingMinutesLine(detail: "These are draft minutes. They update here as processing finishes.")
                        .recordCard()
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                }
                if recordSection == .minutes, let meeting = viewModel.meeting,
                   viewModel.summary == nil, meeting.resolvedAudioFileURL != nil || !meeting.transcriptSegments.isEmpty {
                    Button { openTranscript() } label: {
                        HStack {
                            Text("Transcript and audio").font(.headline)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .recordCard()
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
                if let meeting = viewModel.meeting, meeting.status == .scheduled {
                    Button("Start recording") {
                        meeting.status = .recording
                        do {
                            try modelContext.save()
                            router.navigate(to: .liveRecording(id: meeting.id), in: .home)
                        } catch { actionError = error.localizedDescription }
                    }
                    .buttonStyle(.borderedProminent).padding(.vertical, 8).padding(.horizontal, 16)
                }

                // A short cross-fade between sections, as the system does when a segmented control changes content.
                Group {
                    switch recordSection {
                    case .decisions:
                        MeetingDecisionsList(viewModel: viewModel)
                    case .actions:
                        MeetingActionsList(viewModel: viewModel, onSyncReminders: {
                            Task {
                                do { try await viewModel.syncReviewedTasksToReminders() }
                                catch { actionError = error.localizedDescription }
                            }
                        })
                    case .minutes:
                        if let meeting = viewModel.meeting {
                            MeetingMinutesView(meeting: meeting, viewModel: viewModel,
                                               onOpenPeople: { showPeople = true }, onOpenTranscript: openTranscript)
                        }
                    }
                }
                .id(recordSection)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: recordSection)
            }
        }
        .recordErrorAlert("Could Not Update Record", message: mutationErrorBinding)
    }

    private var mutationErrorBinding: Binding<String?> {
        Binding(
            get: { viewModel.mutationError },
            set: { viewModel.mutationError = $0 }
        )
    }
}

/// Reprocess-minutes UI: confirm alert and a success alert. While it runs the page is disabled so nothing is edited
/// mid-run; the page's own "Improving minutes…" card shows progress and the drafts stay visible as they improve.
@MainActor
private struct ReprocessMinutesFeedback: ViewModifier {
    let isReprocessing: Bool
    @Binding var showConfirmation: Bool
    @Binding var showSuccess: Bool
    let onConfirm: () -> Void

    func body(content: Content) -> some View {
        content
            .disabled(isReprocessing)
            .navigationBarBackButtonHidden(isReprocessing)
            .alert("Reprocess minutes?", isPresented: $showConfirmation) {
                Button("Cancel", role: .cancel) {}
                Button("Reprocess", action: onConfirm)
            } message: {
                Text("This replaces the saved summary, discussion, decisions, and suggested actions using the current transcript. Saved actions are kept.")
            }
            .alert("Minutes reprocessed", isPresented: $showSuccess) {
                Button("OK", role: .cancel) {}
            }
    }
}
