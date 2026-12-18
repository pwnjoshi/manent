import SwiftUI
import SwiftData
import UIKit
import OfflineEngineKit

extension AskAIAssistantSheet {
    // MARK: Conversation memory

    /// Switches `localItems` to the conversation of the current scope. The one being left is kept for the session.
    @MainActor
    func activateConversation() {
        let newKey = VidurSessionStore.key(meetingID: meeting?.id, scope: scope)
        guard newKey != loadedKey else { return }
        if let loadedKey {
            answerTask?.cancel()
            settlePendingItems()
            services.vidurSessions.save(localItems, for: loadedKey)
        }
        loadedKey = newKey
        localItems = services.vidurSessions.items(for: newKey)
        if localItems.isEmpty { loadPersistedHistory() }
    }

    @MainActor
    func persistConversation() {
        guard let loadedKey else { return }
        settlePendingItems()
        services.vidurSessions.save(localItems, for: loadedKey)
    }

    /// Starts a fresh conversation in the current scope and forgets the saved answers of this meeting.
    @MainActor
    func newChat() {
        answerTask?.cancel()
        localItems.removeAll()
        isLocalBusy = false
        queryText = ""
        if let loadedKey { services.vidurSessions.clear(loadedKey) }
        if scope == .thisMeeting, let meeting { try? services.vidurPreferences.remove(meetingID: meeting.id) }
    }

    /// Loads the model while the user is typing, so the first refined answer is warm.
    /// Skipped while minutes are being generated; the engine also refuses then.
    @MainActor
    func startPrewarm() {
        guard let meeting, meeting.status != .processing else { return }
        Task(priority: .utility) { await VidurTieredAnswerService.prewarm() }
    }

    /// Answers saved on this iPhone for this meeting, shown again when no session conversation exists yet.
    @MainActor
    private func loadPersistedHistory() {
        guard localItems.isEmpty, scope == .thisMeeting, let meeting else { return }
        localItems = services.vidurPreferences.history(for: meeting.id).reversed().map { entry in
            VidurConversationItem(prompt: entry.question, answerText: entry.answer,
                                  citations: [], kind: nil, notice: "Saved on this iPhone")
        }
    }

    @MainActor
    func refreshAssistant() {
        assistant = VidurActions.assistantContext(
            modelContext: dataContext, userName: settings?.userProfile?.name, selfNames: selfNames,
            isRecording: isRecordingActive)
    }

    // MARK: Empty state

    @MainActor
    private var recentQuestions: [VidurEmptyState.Recent] {
        var entries = services.vidurPreferences.history
        if let meeting, scope == .thisMeeting {
            entries = entries.filter { $0.meetingID == meeting.id }
        }
        var seen = Set<String>()
        var result: [VidurEmptyState.Recent] = []
        for entry in entries where seen.insert(entry.question).inserted {
            result.append(VidurEmptyState.Recent(
                question: entry.question,
                when: entry.askedAt.formatted(.relative(presentation: .numeric, unitsStyle: .wide))))
            if result.count == 3 { break }
        }
        return result
    }

    @MainActor
    var emptyStateView: some View {
        VidurEmptyState(
            title: VidurGreeting.title(for: assistant),
            insight: VidurInsight.line(for: assistant),
            detail: scopeExplanation,
            suggestions: VidurProactive.smartSuggestions(for: assistant, limit: 4),
            recent: recentQuestions,
            onAsk: { submit($0) })
            .disabled(busy)
    }

    private var scopeExplanation: String {
        guard meeting != nil else { return "Answers come from this meeting\u{2019}s minutes, transcript and notes." }
        switch scope {
        case .thisMeeting: return "Answering from \(meetingTitle). Use the pill below to search a series or all meetings."
        case .thisMeetingAndSeries: return "Answering from the minutes, transcripts and notes of this meeting and its series."
        case .allMeetings: return "Answering from every meeting saved on this iPhone. Answers link to the moment it was said."
        }
    }

    // MARK: Conversation

    @MainActor @ViewBuilder
    func conversationRow(_ item: VidurConversationItem) -> some View {
        if item.pending != nil {
            VStack(alignment: .leading, spacing: 16) {
                VidurPromptBubble(text: item.prompt)
                VidurActionCard(
                    intro: item.pendingIntro,
                    action: pendingBinding(item.id),
                    state: item.pendingState,
                    result: item.result,
                    onConfirm: { confirmPending(item.id) },
                    onCancel: { cancelPending(item.id) },
                    onOpenMeeting: { id in onOpenMeeting(id) })
            }
        } else {
            answerRow(item)
        }
    }

    @MainActor
    private func answerRow(_ item: VidurConversationItem) -> some View {
        let model = VidurAnswerCardModel(
            text: item.answerText,
            citations: item.citations,
            people: item.people,
            tasks: item.relatedTasks,
            suggestions: item.phase == .done ? item.suggestions : [],
            notice: item.notice,
            isRefining: item.phase == .refining,
            currentMeetingID: meeting?.id,
            isWriting: item.phase == .refining && item.tier == .generated,
            completedTaskKeys: item.completedTaskKeys,
            tryInstead: item.kind == .notFound && item.phase == .done
                ? VidurTryInstead.make(for: item.prompt, seriesName: meeting?.seriesName) : [])
        return VidurConversationRow(
            prompt: item.prompt,
            model: model,
            showsSources: services.vidurPreferences.showsSources,
            now: Date(),
            onOpenSource: { openSource($0) },
            onOpenTask: { openTask($0) },
            onToggleTask: { requestCompletion($0, in: item.id) },
            onAsk: { submit($0) },
            onTryInstead: { action in
                switch action {
                case .ask(let question): submit(question)
                case .search(let term): openSearch(term)
                }
            })
    }

    /// Closes Vidur and searches every transcript for `term` in the Search tab.
    @MainActor
    private func openSearch(_ term: String) {
        appState?.pendingSearchQuery = term
        appState?.activeTab = .search
        onDismiss()
    }

    private func isCurrentMeeting(_ citation: VidurCitation) -> Bool {
        citation.meetingID == nil || citation.meetingID == meeting?.id
    }

    private func canPlay(_ citation: VidurCitation) -> Bool {
        citation.hasTimestamp && isCurrentMeeting(citation) && (meeting?.hasAudio ?? true)
    }

    /// Plays the recording at the cited moment, or opens the meeting the source came from.
    @MainActor
    private func openSource(_ citation: VidurCitation) {
        if canPlay(citation) {
            onSeekToCitation(AICitation(timestamp: citation.timestamp, segmentText: citation.quote))
        } else if let meetingID = citation.meetingID, meetingID != meeting?.id, meetingExists(meetingID) {
            onOpenMeeting(meetingID)
        }
    }

    /// Opens the meeting a task belongs to. Tasks of the current meeting close Vidur instead.
    @MainActor
    private func openTask(_ task: VidurQuickTask) {
        if task.meetingID == meeting?.id {
            onDismiss()
        } else if meetingExists(task.meetingID) {
            onOpenMeeting(task.meetingID)
        }
    }

    @MainActor
    private func meetingExists(_ id: UUID) -> Bool {
        ((try? dataContext.fetch(FetchDescriptor<Meeting>())) ?? []).contains { $0.id == id }
    }

    // MARK: Marking an action done

    /// The circle next to an action. Nothing changes until the user confirms in the dialog.
    @MainActor
    private func requestCompletion(_ task: VidurQuickTask, in itemID: UUID) {
        guard !task.isCompleted else { return }
        if let pending = VidurActions.pendingCompletion(for: task, modelContext: dataContext) {
            completion = VidurTaskCompletion(task: task, pending: pending)
        } else if let index = localItems.firstIndex(where: { $0.id == itemID }) {
            localItems[index].notice = "That action is already done or no longer exists."
        }
    }

    @MainActor
    func confirmCompletion(_ request: VidurTaskCompletion) {
        let result = VidurActions.perform(request.pending, modelContext: dataContext, services: services)
        guard result.succeeded else {
            if let index = localItems.lastIndex(where: { item in
                item.relatedTasks.contains { VidurTaskKey.key(for: $0) == VidurTaskKey.key(for: request.task) }
            }) {
                localItems[index].notice = result.message
            }
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        let key = VidurTaskKey.key(for: request.task)
        for index in localItems.indices
        where localItems[index].relatedTasks.contains(where: { VidurTaskKey.key(for: $0) == key }) {
            localItems[index].completedTaskKeys.insert(key)
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        refreshAssistant()
    }

    // MARK: Input

    var inputPlaceholder: String {
        if !items.isEmpty { return "Ask a follow-up, or tell me what to do" }
        switch scope {
        case .allMeetings where meeting != nil: return "Ask about your meetings"
        default: return "Ask or tell Vidur what to do"
        }
    }

    var canSend: Bool {
        !isBusy && !queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @MainActor
    func sendTyped() {
        let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isBusy else { return }
        queryText = ""
        submit(trimmed)
    }
}
