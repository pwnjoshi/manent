import Foundation
import Observation
import OSLog

/// How much text Vidur should produce for an answer.
public enum VidurAnswerLength: String, CaseIterable, Codable, Sendable, Identifiable {
    case brief, standard, detailed
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .brief: return "Brief"
        case .standard: return "Standard"
        case .detailed: return "Detailed"
        }
    }
    /// Upper bound for generated answer tokens passed to the local model.
    public var maxTokens: Int {
        switch self {
        case .brief: return 160
        case .standard: return 320
        case .detailed: return 640
        }
    }
}

/// Which saved meetings Vidur may read when answering.
public enum VidurSearchScope: String, CaseIterable, Codable, Sendable, Identifiable {
    case thisMeeting, thisMeetingAndSeries, allMeetings
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .thisMeeting: return "This Meeting"
        case .thisMeetingAndSeries: return "This Meeting and Series"
        case .allMeetings: return "All Meetings"
        }
    }
}

/// One saved Vidur question and its answer. Stored only on this iPhone.
public struct VidurHistoryEntry: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var meetingID: UUID?
    public var question: String
    public var answer: String
    public var askedAt: Date

    public init(id: UUID = UUID(), meetingID: UUID?, question: String, answer: String, askedAt: Date = Date()) {
        self.id = id
        self.meetingID = meetingID
        self.question = question
        self.answer = answer
        self.askedAt = askedAt
    }
}

/// Vidur preferences shared by Settings and every Vidur surface.
/// The selected local model stays owned by the existing offline model settings.
///
/// The choices live in UserDefaults. The question history is meeting content, so it lives in a file kept out of
/// device backups like the meetings themselves; the first load after the update moves it out of UserDefaults.
@MainActor
@Observable
public final class VidurPreferences {
    public static let shared = VidurPreferences()

    /// UserDefaults keys for each stored preference.
    private enum Key {
        static let answerLength = PersistenceKeys.vidurAnswerLength
        static let searchScope = PersistenceKeys.vidurSearchScope
        static let showSources = PersistenceKeys.vidurShowSources
        static let history = PersistenceKeys.vidurHistory
    }

    private let defaults: UserDefaults
    @ObservationIgnored private let historyFileURL: URL?
    @ObservationIgnored private var loadFailure: String?
    /// False while the history file exists but cannot be read yet; changes wait until it has been read.
    @ObservationIgnored private var historyLoaded = false
    @ObservationIgnored private let logger = Logger(subsystem: AppLog.subsystem, category: "VidurHistory")
    public var answerLength: VidurAnswerLength {
        didSet { defaults.set(answerLength.rawValue, forKey: Key.answerLength) }
    }
    public var searchScope: VidurSearchScope {
        didSet { defaults.set(searchScope.rawValue, forKey: Key.searchScope) }
    }
    public var showsSources: Bool {
        didSet { defaults.set(showsSources, forKey: Key.showSources) }
    }
    public private(set) var history: [VidurHistoryEntry] = []

    nonisolated public static func defaultHistoryURL() -> URL? {
        URL.applicationSupportDirectory.appendingPathComponent("Manent/VidurHistory.json")
    }

    /// Pass `historyFileURL: nil` to keep the history in memory only (tests).
    public init(defaults: UserDefaults = .standard, historyFileURL: URL? = VidurPreferences.defaultHistoryURL()) {
        self.defaults = defaults
        self.historyFileURL = historyFileURL
        // Voice mode was removed. Drop its two old switches so no stale setting stays behind.
        for legacyKey in PersistenceKeys.legacyVidurKeys {
            defaults.removeObject(forKey: legacyKey)
        }
        answerLength = defaults.string(forKey: Key.answerLength).flatMap(VidurAnswerLength.init) ?? .standard
        searchScope = defaults.string(forKey: Key.searchScope).flatMap(VidurSearchScope.init) ?? .thisMeeting
        showsSources = defaults.object(forKey: Key.showSources) as? Bool ?? true
        loadHistoryIfNeeded()
    }

    private func loadHistoryIfNeeded() {
        guard !historyLoaded else { return }
        switch SettingsMigratedFile.read(historyFileURL, legacyDefaults: defaults, legacyKey: Key.history) {
        case .unreadable:
            return
        case .empty:
            historyLoaded = true
        case .found(let data, let fromSettings):
            historyLoaded = true
            do { history = try JSONDecoder().decode([VidurHistoryEntry].self, from: data) }
            catch {
                history = []
                loadFailure = error.localizedDescription
                return
            }
            guard fromSettings, historyFileURL != nil else { return }
            do {
                try writeHistory()
                SettingsMigratedFile.finishMove(legacyDefaults: defaults, legacyKey: Key.history)
            } catch {
                // The settings copy stays and the move is tried again on the next launch.
                logger.error("Could not move Vidur history out of settings yet")
            }
        }
    }

    public func record(_ entry: VidurHistoryEntry) {
        loadHistoryIfNeeded()
        guard historyLoaded else { return }
        history.insert(entry, at: 0)
        if history.count > 200 { history.removeLast(history.count - 200) }
        persistHistory()
    }

    public func history(for meetingID: UUID) -> [VidurHistoryEntry] {
        loadHistoryIfNeeded()
        return history.filter { $0.meetingID == meetingID }
    }

    public func clearHistory() {
        history = []
        loadFailure = nil
        historyLoaded = true
        removeHistoryFiles()
    }

    public func remove(meetingID: UUID) throws {
        loadHistoryIfNeeded()
        guard historyLoaded else { throw SidecarStoreError.unavailable("Vidur history") }
        if loadFailure != nil { throw SidecarStoreError.corrupt("Vidur history") }
        history.removeAll { $0.meetingID == meetingID }
        persistHistory()
    }

    /// Removes private Vidur history and user choices. The selected downloaded
    /// model is owned by OfflineEngineKit and is deliberately preserved.
    public func eraseAll() {
        history = []
        loadFailure = nil
        answerLength = .standard
        searchScope = .thisMeeting
        showsSources = true
        historyLoaded = true
        removeHistoryFiles()
        defaults.removeObject(forKey: Key.answerLength)
        defaults.removeObject(forKey: Key.searchScope)
        defaults.removeObject(forKey: Key.showSources)
    }

    /// False while the history file exists but has not been read yet.
    public var isEmpty: Bool {
        loadHistoryIfNeeded()
        return historyLoaded && history.isEmpty
    }

    private func persistHistory() {
        do { try writeHistory() } catch { logger.error("Could not save Vidur history") }
    }

    private func writeHistory() throws {
        guard let historyFileURL else { return }
        try ProtectedJSONFile.write(history, to: historyFileURL, excludedFromBackup: true)
    }

    private func removeHistoryFiles() {
        do { try SettingsMigratedFile.remove(historyFileURL) } catch { logger.error("Could not delete Vidur history") }
        defaults.removeObject(forKey: Key.history)
    }
}
