import SwiftUI
import SwiftData
import UIKit
import OfflineEngineKit

extension AskAIAssistantSheet {
    // MARK: Routing

    /// Everything the user says or taps goes through here: chat, commands, then questions.
    @MainActor
    func submit(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        guard meeting != nil else { send(trimmed); return }

        if let index = localItems.lastIndex(where: { $0.pending != nil && $0.pendingState == .awaiting }),
           index == localItems.count - 1, let decision = VidurConfirmation.answer(to: trimmed) {
            let id = localItems[index].id
            if decision { confirmPending(id) } else { cancelPending(id) }
            return
        }

        let seed = Int.random(in: 0..<10_000)
        switch VidurConversationRouter.route(trimmed, context: assistant, seed: seed) {
        case .smallTalk(let reply):
            appendNote(prompt: trimmed, text: reply.text, suggestions: reply.suggestions)
        case .reply(let reply):
            appendNote(prompt: trimmed, text: reply, suggestions: VidurProactive.suggestions(for: assistant, limit: 3))
        case .command(let command):
            run(command, prompt: trimmed)
        case .question(let question):
            send(question)
        }
    }

    @MainActor
    private func appendNote(prompt: String, text: String, suggestions: [String]) {
        var item = VidurConversationItem(prompt: prompt, answerText: text, citations: [], kind: nil, notice: nil)
        item.isNote = true
        item.tier = .structured
        item.suggestions = suggestions
        localItems.append(item)
    }

    // MARK: Commands

    @MainActor
    private func run(_ command: VidurCommand, prompt: String) {
        let prepared = VidurActions.prepare(command, current: meeting, modelContext: dataContext,
                                            isRecording: isRecordingActive)
        switch prepared {
        case .confirm(let action, let intro):
            var item = VidurConversationItem(prompt: prompt, answerText: "", citations: [], kind: nil, notice: nil)
            item.isNote = true
            item.pending = action
            item.pendingIntro = intro
            localItems.append(item)
        case .openMeeting(let id, let title):
            appendNote(prompt: prompt, text: "Opening \(title).", suggestions: [])
            onOpenMeeting(id)
        case .openScreen(let screen):
            appendNote(prompt: prompt, text: "Opening \(screen.title).", suggestions: [])
            open(screen)
        case .message(let text):
            appendNote(prompt: prompt, text: text, suggestions: VidurProactive.suggestions(for: assistant, limit: 3))
        }
    }

    func pendingBinding(_ id: UUID) -> Binding<VidurPendingAction> {
        Binding(
            get: { localItems.first(where: { $0.id == id })?.pending ?? VidurPendingAction(kind: .startRecording) },
            set: { newValue in
                if let index = localItems.firstIndex(where: { $0.id == id }) { localItems[index].pending = newValue }
            })
    }

    @MainActor
    func confirmPending(_ id: UUID) {
        guard let index = localItems.firstIndex(where: { $0.id == id }),
              let pending = localItems[index].pending, localItems[index].pendingState == .awaiting else { return }
        if case .startRecording = pending.kind, isRecordingActive {
            localItems[index].result = VidurActionResult(
                message: String(localized: "A recording is already running, so I didn\u{2019}t start another one."), succeeded: false)
            localItems[index].pendingState = .done
            return
        }
        let result = VidurActions.perform(pending, modelContext: dataContext, services: services)
        localItems[index].result = result
        localItems[index].pendingState = .done
        refreshAssistant()
        if let recordingID = result.recordingMeetingID { openRecorder(recordingID) }
    }

    @MainActor
    func cancelPending(_ id: UUID) {
        guard let index = localItems.firstIndex(where: { $0.id == id }),
              localItems[index].pendingState == .awaiting else { return }
        localItems[index].pendingState = .cancelled
    }

    @MainActor
    private func openRecorder(_ meetingID: UUID) {
        appState?.activeTab = .home
        onDismiss()
        router?.navigate(to: .liveRecording(id: meetingID), in: .home)
    }

    @MainActor
    func open(_ screen: VidurScreen) {
        switch screen {
        case .home: appState?.activeTab = .home
        case .actions: appState?.activeTab = .actionItems
        case .search: appState?.activeTab = .search
        case .settings:
            appState?.activeTab = .home
            router?.navigate(to: .settings, in: .home)
        }
        onDismiss()
    }

    // MARK: Asking

    @MainActor
    private func send(_ question: String) {
        guard !isBusy else { return }
        guard let meeting else { onAsk(question); return }
        // A new question stops the previous one. Its best answer so far stays in the conversation.
        answerTask?.cancel()
        settlePendingItems()
        let sources = sourceMeetings(for: meeting)
        // Saved minutes feed the instant tier for this meeting only. Wider scopes still give the
        // deep answer the minutes of every meeting in scope.
        let current = VidurMeetingFacts.make(from: meeting)
        let facts: VidurMeetingFacts? = scope == .thisMeeting ? current : nil
        let extraFacts: [VidurMeetingFacts] = scope == .thisMeeting ? [] : otherMeetingFacts(for: meeting, current: current)
        let request = VidurTieredRequest(
            question: question, sources: sources, facts: facts, length: services.vidurPreferences.answerLength,
            allowRefinement: meeting.status != .processing, additionalFacts: extraFacts,
            history: conversationHistory(),
            userDisabledRefinement: !VidurDeepAnswerSetting.isEnabled,
            selfNames: selfNames,
            widerScopes: scope == .allMeetings ? [] : widerScopes(for: meeting))
        let item = VidurConversationItem(prompt: question, answerText: "", citations: [], kind: nil, notice: nil,
                                         phase: .searching)
        let itemID = item.id
        let meetingID = meeting.id
        localItems.append(item)
        isLocalBusy = true
        answerTask = Task { @MainActor in
            for await update in VidurTieredAnswerService.stream(request) {
                guard !Task.isCancelled else { return }
                apply(update, itemID: itemID, meetingID: meetingID, question: question)
            }
            if !Task.isCancelled, let index = localItems.firstIndex(where: { $0.id == itemID }),
               localItems[index].phase != .done {
                settlePendingItems()
            }
            if !Task.isCancelled { isLocalBusy = false }
        }
    }

    @MainActor
    private func apply(_ update: VidurAnswerUpdate, itemID: UUID, meetingID: UUID, question: String) {
        guard let index = localItems.firstIndex(where: { $0.id == itemID }) else { return }
        if let answer = update.answer {
            localItems[index].answerText = answer.text
            localItems[index].citations = answer.citations
            localItems[index].kind = answer.kind
            localItems[index].notice = answer.notice
            localItems[index].people = answer.people
            localItems[index].relatedTasks = answer.relatedTasks
            localItems[index].suggestions = answer.suggestions
        }
        localItems[index].tier = update.tier
        switch update.stage {
        case .instant, .refining:
            localItems[index].phase = .refining
        case .final:
            localItems[index].phase = .done
            if let answer = update.answer {
                if answer.kind == .notFound, answer.citations.isEmpty {
                    // Say plainly that nothing was found and offer questions that can work, in the user's language.
                    let ideas = answer.suggestions.isEmpty ? VidurQuickAnswerer.defaultSuggestions : answer.suggestions
                    localItems[index].answerText = VidurFallback.notFound(
                        base: answer.text, suggestions: ideas, language: VidurAnswerLanguage.detect(question))
                }
                if localItems[index].suggestions.isEmpty, answer.kind != .failed {
                    let intent: VidurQuickIntent? = answer.relatedTasks.isEmpty ? nil : .tasks
                    localItems[index].suggestions = VidurProactive.followUps(after: intent, asked: question, context: assistant)
                }
                if answer.isRecordable {
                    services.vidurPreferences.record(VidurHistoryEntry(
                        meetingID: meetingID, question: question, answer: localItems[index].answerText))
                }
            }
            isLocalBusy = false
            if let loadedKey { services.vidurSessions.save(localItems, for: loadedKey) }
        }
    }

    /// Ends any answer that was still running: keeps what it has, drops an empty placeholder.
    @MainActor
    func settlePendingItems() {
        localItems.removeAll { $0.phase != .done && $0.answerText.isEmpty }
        for index in localItems.indices where localItems[index].phase != .done {
            localItems[index].phase = .done
            localItems[index].notice = "Stopped before refinement finished."
        }
        isLocalBusy = false
    }

    /// The last four finished question and answer pairs, so "and who owns it?" follows the previous question.
    @MainActor
    private func conversationHistory() -> [VidurChatTurn] {
        let usable = localItems.filter { item in
            guard item.phase == .done, !item.isNote, item.pending == nil, !item.answerText.isEmpty else { return false }
            return item.kind != .failed && item.kind != .unavailable
        }
        return usable.suffix(4).map { VidurChatTurn(question: $0.prompt, answer: VidurScopeNote.strip($0.answerText)) }
    }

    /// What Vidur may search when this meeting has not happened or cannot answer: the series first, then the
    /// other meetings (the 20 most recent of each).
    @MainActor
    private func widerScopes(for meeting: Meeting) -> [VidurWiderScope] {
        let context = meeting.modelContext ?? modelContext
        var others = ((try? context.fetch(FetchDescriptor<Meeting>())) ?? []).filter { $0.id != meeting.id }
        others.sort { $0.createdAt < $1.createdAt }
        var scopes: [VidurWiderScope] = []
        if scope == .thisMeeting, let seriesID = meeting.seriesID {
            let related = Array(others.filter { $0.seriesID == seriesID }.suffix(20))
            if !related.isEmpty {
                scopes.append(VidurWiderScope(
                    kind: .series, sources: related.map { VidurSourceMeeting.make(from: $0) },
                    facts: related.map { VidurMeetingFacts.make(from: $0) }))
            }
        }
        let recent = Array(others.suffix(20))
        if !recent.isEmpty {
            scopes.append(VidurWiderScope(
                kind: .allMeetings, sources: recent.map { VidurSourceMeeting.make(from: $0) },
                facts: recent.map { VidurMeetingFacts.make(from: $0) }))
        }
        return scopes
    }

    /// Minutes of the other meetings in scope (the 20 most recent), with the current meeting last.
    @MainActor
    private func otherMeetingFacts(for meeting: Meeting, current: VidurMeetingFacts) -> [VidurMeetingFacts] {
        let context = meeting.modelContext ?? modelContext
        let all = (try? context.fetch(FetchDescriptor<Meeting>())) ?? []
        var others: [Meeting]
        switch scope {
        case .thisMeeting:
            return []
        case .thisMeetingAndSeries:
            guard let seriesID = meeting.seriesID else { return [current] }
            others = all.filter { $0.seriesID == seriesID && $0.id != meeting.id }
        case .allMeetings:
            others = all.filter { $0.id != meeting.id }
        }
        others.sort { $0.createdAt < $1.createdAt }
        return others.suffix(20).map { VidurMeetingFacts.make(from: $0) } + [current]
    }

    @MainActor
    private func sourceMeetings(for meeting: Meeting) -> [VidurSourceMeeting] {
        let current = VidurSourceMeeting.make(from: meeting)
        switch scope {
        case .thisMeeting:
            return [current]
        case .thisMeetingAndSeries:
            guard let seriesID = meeting.seriesID else { return [current] }
            let context = meeting.modelContext ?? modelContext
            let all = (try? context.fetch(FetchDescriptor<Meeting>())) ?? []
            var related = all.filter { $0.seriesID == seriesID && $0.id != meeting.id }
            related.sort { $0.createdAt < $1.createdAt }
            return related.map { VidurSourceMeeting.make(from: $0) } + [current]
        case .allMeetings:
            let context = meeting.modelContext ?? modelContext
            let all = (try? context.fetch(FetchDescriptor<Meeting>())) ?? []
            var others = all.filter { $0.id != meeting.id }
            others.sort { $0.createdAt < $1.createdAt }
            return others.map { VidurSourceMeeting.make(from: $0) } + [current]
        }
    }
}
