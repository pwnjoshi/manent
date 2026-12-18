import SwiftUI
import SwiftData
import OfflineEngineKit

/// Transcript and audio page. Works pushed in a NavigationStack or in a sheet.
public struct MeetingTranscriptScreen: View {
    private let meetingId: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppState.self) private var appState: AppState?
    @Query private var meetings: [Meeting]
    @AppStorage(HindiScriptPreference.key) private var hindiScript = HindiScriptStyle.devanagari.rawValue

    @State private var audio = TranscriptAudioController()
    @State private var corrections: [TranscriptCorrection] = []
    /// Speakers offered by "Change speaker". Rebuilt with the cards; row rendering must not touch SwiftData.
    @State private var speakerChoices: [Speaker] = []
    @State private var cards: [TranscriptCard] = []
    @State private var activeCardID: UUID?
    @State private var audioAvailable = false
    @State private var isProcessing = false
    @State private var isSearchOpen = false
    @State private var query = ""
    @State private var revision = 0
    @State private var scrollHoldUntil = Date.distantPast
    @State private var reviewingCorrection: TranscriptCorrection?
    @State private var editingCard: TranscriptCard?
    @State private var reassigningCard: TranscriptCard?
    @State private var errorMessage: String?
    @FocusState private var searchFocused: Bool

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    public init(meetingId: UUID) {
        self.meetingId = meetingId
        _meetings = Query(filter: #Predicate<Meeting> { $0.id == meetingId })
    }

    private var meeting: Meeting? { meetings.first }

    private var visibleCards: [TranscriptCard] {
        guard TranscriptSearch.isActive(query) else { return cards }
        return cards.filter {
            TranscriptSearch.matches($0.text, query: query) || TranscriptSearch.matches($0.speakerName, query: query)
                || TranscriptSearch.matches(HindiScriptPreference.display($0.text, raw: hindiScript), query: query)
        }
    }

    // MARK: Body

    public var body: some View {
        VStack(spacing: 0) {
            header
            if isSearchOpen { searchField }
            content
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { playerArea }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            configureAudio()
            refreshProcessing()
            rebuildCards()
        }
        .onDisappear {
            audio.unload()
            audio.onTimeChange = nil
            audioAvailable = false
        }
        .onReceive(ticker) { _ in refreshProcessing() }
        // Attributes only: reading the speaker relationship here would fault it on every render.
        // Speaker changes made on this screen refresh through `revision`.
        .onChange(of: meeting?.orderedTranscriptSegments.map {
            TranscriptRevision(id: $0.id, text: $0.text, start: $0.startTime, end: $0.endTime)
        }) { _, _ in rebuildCards() }
        .onChange(of: meeting?.offlineAnalysisData) { _, _ in rebuildCards() }
        .onChange(of: revision) { _, _ in rebuildCards() }
        .onChange(of: isProcessing) { _, _ in rebuildCards() }
        .onChange(of: meeting?.audioFileURL) { _, _ in loadAudio() }
        .onChange(of: activeCardID) { _, newValue in autoScrollTarget = newValue }
        .sheet(item: $editingCard) { card in
            TranscriptCardEditSheet(card: card) { edits in saveEdits(edits) }
        }
        .sheet(item: $reassigningCard) { card in
            SpeakerReassignSheet(
                availableSpeakers: speakerChoices,
                currentSpeaker: speaker(for: card),
                onSelect: { speaker in
                    reassign(card, to: speaker)
                    reassigningCard = nil
                },
                onDismiss: { reassigningCard = nil }
            )
        }
        .alert("Transcript comparison", isPresented: Binding(
            get: { reviewingCorrection != nil },
            set: { if !$0 { reviewingCorrection = nil } }
        )) {
            Button("OK", role: .cancel) { reviewingCorrection = nil }
        } message: {
            if let correction = reviewingCorrection {
                if let replacement = correction.replacement {
                    Text("Original: \(correction.original)\nAudio retry: \(replacement)")
                } else {
                    let note = correction.contextFavorsAlternative == true
                        ? "The surrounding conversation favors the live caption. Listen back to confirm."
                        : "The audio retry did not confirm the alternate wording."
                    Text("\(note)\nLive caption: \(correction.alternative)")
                }
            }
        }
        .alert("Couldn't save", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // Scroll requests travel through this state so the ScrollViewReader below can react.
    @State private var autoScrollTarget: UUID?

    // MARK: Header

    private var header: some View {
        ZStack {
            Text("Transcript")
                .font(.headline)
                .foregroundStyle(Theme.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            HStack {
                circleButton(systemName: "chevron.left", label: "Back") { dismiss() }
                Spacer()
                circleButton(systemName: isSearchOpen ? "xmark" : "magnifyingglass",
                             label: isSearchOpen ? "Close search" : "Search transcript") {
                    toggleSearch()
                }
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
    }

    private func circleButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .scaledFont(size: 17, weight: .semibold, maximumScale: 1.3)
                .foregroundStyle(Theme.Colors.textPrimary)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.6), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var searchField: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.Colors.textSecondary)
            TextField("Search words or speakers", text: $query)
                .focused($searchFocused)
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.Colors.textTertiary)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm + 2)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.Colors.cardBackground))
        .padding(.horizontal, Spacing.lg)
        .padding(.bottom, Spacing.sm)
    }

    private func toggleSearch() {
        isSearchOpen.toggle()
        if isSearchOpen {
            searchFocused = true
        } else {
            query = ""
            searchFocused = false
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if meeting == nil {
            emptyState(icon: "questionmark.folder", title: "This meeting is no longer available", detail: nil)
        } else if cards.isEmpty {
            emptyContent
        } else {
            let shown = visibleCards
            if shown.isEmpty {
                emptyState(icon: "magnifyingglass", title: "No matches", detail: "Nothing in this transcript matches \u{201C}\(query)\u{201D}.")
            } else {
                transcriptList(shown)
            }
        }
    }

    private func transcriptList(_ shown: [TranscriptCard]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    let unclear = unclearCount
                    if unclear > 0 { unclearBanner(count: unclear) }
                    if isProcessing {
                        Label("Editing is unavailable while the transcript is being processed.", systemImage: "hourglass")
                            .font(.footnote)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Spacing.xs)
                    }
                    ForEach(shown) { card in
                        cardRow(card)
                            .id(card.id)
                    }
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.sm)
                .padding(.bottom, Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(
                DragGesture(minimumDistance: 8).onChanged { _ in
                    scrollHoldUntil = Date().addingTimeInterval(4)
                }
            )
            .onChange(of: autoScrollTarget) { _, target in
                guard let target, Date() >= scrollHoldUntil, !isSearchOpen || !TranscriptSearch.isActive(query) else { return }
                if reduceMotion {
                    proxy.scrollTo(target, anchor: .center)
                } else {
                    withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(target, anchor: .center) }
                }
            }
        }
    }

    private func cardRow(_ card: TranscriptCard) -> some View {
        Button {
            guard audioAvailable else { return }
            audio.play(from: card.start)
        } label: {
            TranscriptCardView(card: card, isActive: card.id == activeCardID, query: query,
                               isUnclear: isUnclear(card))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.accessibilityText)
        .accessibilityHint(audioAvailable ? "Plays the recording from here" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(card.id == activeCardID ? .isSelected : [])
        .accessibilityAction(named: "Edit text") { if !isProcessing { editingCard = card } }
        .accessibilityAction(named: "Change speaker") { if !isProcessing { reassigningCard = card } }
        .contextMenu {
            if let (line, correction) = correction(for: card) {
                if correction.replacement != nil {
                    Button("Restore original text", systemImage: "arrow.uturn.backward") {
                        saveEdits([line.id: correction.original])
                    }
                    .disabled(isProcessing)
                } else {
                    Button("Confirm displayed wording", systemImage: "checkmark") {
                        saveEdits([line.id: line.text], confirmUnchanged: true)
                    }
                    .disabled(isProcessing)
                }
                Button("Review transcript comparison", systemImage: "text.bubble") {
                    reviewingCorrection = correction
                }
            }
            Button { editingCard = card } label: { Label("Edit text", systemImage: "pencil") }
                .disabled(isProcessing)
            Button { reassigningCard = card } label: { Label("Change speaker", systemImage: "person.2") }
                .disabled(isProcessing || speakerChoices.isEmpty)
        }
    }

    // MARK: Unclear passages

    /// True when the speech engine's audio retry could not confirm a line of this card.
    private func isUnclear(_ card: TranscriptCard) -> Bool {
        guard let match = correction(for: card) else { return false }
        return match.1.replacement == nil
    }

    private var unclearCount: Int { cards.filter(isUnclear).count }

    private func unclearBanner(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(count == 1 ? "1 passage may be wrong" : "\(count) passages may be wrong")
                .font(.subheadline.weight(.semibold))
            Text("Crosstalk or low volume. Tap a highlighted line to listen, and press and hold it to correct it.")
                .font(.footnote)
                .foregroundStyle(Theme.Colors.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.yellow.opacity(0.18), in: RoundedRectangle(cornerRadius: Spacing.Radius.cardCompact, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Empty states

    @ViewBuilder
    private var emptyContent: some View {
        let state = meeting?.analysisPhase
        if isProcessing || (meeting?.status == .processing && state != .failed && state != .paused && state != .speakerReview) {
            emptyState(icon: "waveform", title: "Transcribing\u{2026}",
                       detail: "The transcript appears when processing finishes.")
        } else if state == .failed {
            emptyState(icon: "exclamationmark.triangle", title: "The transcript could not be created",
                       detail: "Processing needs attention. Open the meeting to try again.")
        } else if state == .paused {
            emptyState(icon: "pause.circle", title: "Processing is paused",
                       detail: "The transcript appears when processing finishes.")
        } else if meeting?.resolvedAudioFileURL != nil || audioAvailable {
            emptyState(icon: "waveform.slash", title: "No speech was recognized in this recording",
                       detail: "You can still play the audio below.")
        } else {
            emptyState(icon: "text.bubble", title: "No transcript yet",
                       detail: "There is no recording for this meeting.")
        }
    }

    private func emptyState(icon: String, title: String, detail: String?) -> some View {
        VStack(spacing: Spacing.md) {
            Spacer(minLength: Spacing.xl)
            Image(systemName: icon)
                .scaledFont(size: 40, maximumScale: 1.5)
                .foregroundStyle(Theme.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.Colors.textPrimary)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
            Spacer(minLength: Spacing.xl)
        }
        .padding(.horizontal, Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: Player

    @ViewBuilder
    private var playerArea: some View {
        if meeting != nil {
            Group {
                if audioAvailable {
                    TranscriptPlayerBar(audio: audio)
                } else {
                    TranscriptAudioUnavailableBar()
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.sm)
            .padding(.top, Spacing.xs)
        }
    }

    // MARK: Data

    /// The segment fields watched for changes, so the cards rebuild without touching relationships.
    private struct TranscriptRevision: Equatable {
        let id: UUID
        let text: String
        let start: TimeInterval
        let end: TimeInterval
    }

    private func rebuildCards() {
        guard let meeting else {
            cards = []
            corrections = []
            speakerChoices = []
            return
        }
        corrections = meeting.offlineAnalysisData.flatMap {
            try? JSONDecoder().decode(MeetingAnalysisCheckpoint.self, from: $0)
        }?.transcriptCorrections ?? []
        let ordered = meeting.orderedTranscriptSegments
        let refs = ordered.map {
            TranscriptSegmentRef(id: $0.id, sequenceIndex: $0.sequenceIndex, start: $0.startTime)
        }
        let used = TranscriptUsage.usedSegmentIDs(checkpointData: meeting.offlineAnalysisData, segments: refs)
        cards = TranscriptCardBuilder.build(segments: ordered, used: used)
        // Resolved once here, never while rows render: walking SwiftData speaker relationships inside each
        // row's context menu faulted and re-observed every speaker on every pass, and the resulting
        // invalidations kept the list re-rendering until the 10 s watchdog killed the app (0x8BADF00D).
        speakerChoices = availableSpeakers()
        activeCardID = TranscriptCardBuilder.activeCardID(at: audio.currentTime, in: cards)
    }

    private func refreshProcessing() {
        let running = OfflineAnalysisBackgroundScheduler.isRunning(meetingID: meetingId)
        if running != isProcessing { isProcessing = running }
    }

    // MARK: Audio

    private func configureAudio() {
        audio.isRecordingActive = { [appState] in appState?.isRecordingActive ?? false }
        audio.onTimeChange = { time in
            let id = TranscriptCardBuilder.activeCardID(at: time, in: cards)
            if id != activeCardID { activeCardID = id }
        }
        loadAudio()
    }

    private func loadAudio() {
        audio.load(url: meeting?.resolvedAudioFileURL)
        audioAvailable = audio.isLoaded
    }

    // MARK: Editing

    private func speaker(for card: TranscriptCard) -> Speaker? {
        guard let id = card.speakerID else { return nil }
        return meeting?.transcriptSegments.first { $0.speaker?.id == id }?.speaker
    }

    private func availableSpeakers() -> [Speaker] {
        guard let meeting else { return [] }
        var seen = Set<UUID>()
        var result: [Speaker] = []
        for speaker in meeting.participants + meeting.transcriptSegments.compactMap(\.speaker)
        where seen.insert(speaker.id).inserted {
            result.append(speaker)
        }
        return result
    }

    private func correction(for card: TranscriptCard) -> (TranscriptCardLine, TranscriptCorrection)? {
        for line in card.lines where !line.isEdited {
            if let match = corrections.first(where: {
                abs($0.start - line.start) < 0.01 && abs($0.end - line.end) < 0.01
                    && ($0.replacement ?? $0.original) == line.text
            }) {
                return (line, match)
            }
        }
        return nil
    }

    private func saveEdits(_ edits: [UUID: String], confirmUnchanged: Bool = false) {
        guard let meeting, !isProcessing else { return }
        var changed = false
        for segment in meeting.transcriptSegments {
            guard let draft = edits[segment.id] else { continue }
            let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed != segment.text || (confirmUnchanged && !segment.isEdited) {
                segment.updateText(trimmed)
                changed = true
            }
        }
        guard changed else { return }
        persist()
    }

    private func reassign(_ card: TranscriptCard, to speaker: Speaker) {
        guard let meeting, !isProcessing else { return }
        let ids = Set(card.lines.map(\.id))
        for segment in meeting.transcriptSegments where ids.contains(segment.id) {
            segment.speaker = speaker
        }
        persist()
    }

    private func persist() {
        do {
            try modelContext.save()
        } catch {
            errorMessage = String(localized: "Your change could not be saved. Please try again.")
        }
        revision += 1
    }
}

// MARK: - Card

/// One speaker's card in the transcript, highlighted while playing, when used in the minutes or unclear.
private struct TranscriptCardView: View {
    let card: TranscriptCard
    let isActive: Bool
    let query: String
    /// The line may be wrong (crosstalk or low volume); drawn in yellow with "Unclear · tap to listen".
    var isUnclear = false
    @AppStorage(HindiScriptPreference.key) private var hindiScript = HindiScriptStyle.devanagari.rawValue

    private var background: Color {
        if isUnclear { return Color.yellow.opacity(0.16) }
        return card.isUsedInMinutes ? Theme.Colors.manentAccent.opacity(0.07) : Theme.Colors.cardBackground
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(Color(hex: card.colorHex))
                .frame(width: 26, height: 26)
                .overlay(
                    Text(card.initials)
                        .scaledFont(size: 11, weight: .semibold, maximumScale: 1.2)
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.6)
                )
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: Spacing.sm) {
                    Text(card.speakerName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.Colors.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: Spacing.sm)
                    Text(card.timeText)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Theme.Colors.textSecondary)
                }
                .frame(minHeight: 26)
                Text(TranscriptSearch.highlighted(HindiScriptPreference.display(card.text, raw: hindiScript), query: query))
                    .font(.callout)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if card.isUsedInMinutes || isUnclear {
                    HStack(spacing: 8) {
                        if card.isUsedInMinutes {
                            Text("Used in minutes")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Theme.Colors.manentAccent)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Theme.Colors.manentAccent.opacity(0.12)))
                        }
                        Spacer(minLength: 0)
                        if isUnclear {
                            Label("Unclear \u{00B7} tap to listen", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .background(RoundedRectangle(cornerRadius: Spacing.Radius.cardCompact, style: .continuous).fill(background))
        .overlay(
            RoundedRectangle(cornerRadius: Spacing.Radius.cardCompact, style: .continuous)
                .stroke(isActive ? Theme.Colors.manentAccent : Color.yellow.opacity(0.6),
                        lineWidth: isActive ? 2 : (isUnclear ? 1 : 0))
        )
        .contentShape(RoundedRectangle(cornerRadius: Spacing.Radius.cardCompact, style: .continuous))
    }
}
