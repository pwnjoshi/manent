import Foundation
import OSLog
import SwiftData
import OfflineEngineKit

/// Lets a connected PC test a real meeting without anyone tapping the phone. Development builds only (Debug, or the
/// CI IPA built with `MANENT_DIAGNOSTICS`); an App Store build ignores it.
///
/// Launch the app with environment variables, for example with pymobiledevice3:
///
///     pymobiledevice3 developer dvt launch com.manent.app.<team> \
///         --env "MANENT_DIAG_MEETING=Weekly review" --env MANENT_DIAG_REPROCESS=1
///
/// - `MANENT_DIAG_MEETING`: part of a meeting title, any case. The newest matching meeting is opened on the
///   Meetings tab.
/// - `MANENT_DIAG_REPROCESS=1`: then rewrite that meeting's minutes, exactly as More > Reprocess Minutes does. The
///   meeting is opened first, so screenshots show the draft minutes improving while the passes run.
///
/// The log says only whether a meeting was found, whether reprocessing succeeded (with the error's own message when
/// it did not) and the minutes steps' timings; it never writes the title or any
/// meeting content.
@MainActor
enum DiagnosticMeetingLauncher {
    /// The meeting to open, by title fragment, and whether to reprocess its minutes first.
    struct Request: Equatable {
        let titleFragment: String
        let reprocess: Bool
    }

    private static let log = Logger(subsystem: AppLog.subsystem, category: "diagnostics")

    /// The request in `environment`, or nil when there is none or the build does not allow diagnostics.
    static func request(environment: [String: String] = ProcessInfo.processInfo.environment,
                        isAvailable: Bool = AppDiagnostics.isAvailable) -> Request? {
        guard isAvailable else { return nil }
        let title = environment["MANENT_DIAG_MEETING"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return nil }
        return Request(titleFragment: title, reprocess: environment["MANENT_DIAG_REPROCESS"] == "1")
    }

    /// The newest meeting whose title contains the fragment, ignoring case.
    static func newestMeeting(matching fragment: String, in meetings: [Meeting], recordedOnly: Bool = false) -> Meeting? {
        meetings.filter { $0.title.localizedCaseInsensitiveContains(fragment) }
            // A repeating meeting has scheduled copies with the same title and no transcript; reprocessing needs one
            // that was recorded.
            .filter { !recordedOnly || ($0.status == .completed && !$0.transcriptSegments.isEmpty) }
            .max { ($0.scheduledStartTime ?? $0.createdAt) < ($1.scheduledStartTime ?? $1.createdAt) }
    }

    /// Runs the request once the store is open: opens the meeting, then optionally reprocesses it.
    static func runIfRequested(container: ModelContainer, services: AppEnvironment, appState: AppState,
                               router: NavigationRouter) async {
        guard let request = request() else { return }
        let context = container.mainContext
        let meetings = (try? context.fetch(FetchDescriptor<Meeting>())) ?? []
        guard let meeting = newestMeeting(matching: request.titleFragment, in: meetings, recordedOnly: request.reprocess) else {
            log.notice("diagnostic launch: no matching meeting")
            return
        }
        let id = meeting.id
        // Give the root view a moment to restore its own navigation first, so it does not replace this one.
        try? await Task.sleep(for: .seconds(1))
        appState.activeTab = .home
        router.homePath = [.meetingDetail(id: id)]
        if request.reprocess {
            log.notice("diagnostic launch: reprocessing")
            do {
                try await services.analysisCoordinator(context: context).reprocessMinutes(meetingID: id, model: VidurModel.selected)
                log.notice("diagnostic launch: reprocess finished")
            } catch {
                // The error's type and the app's own message for it; neither carries meeting text.
                let kind = String(describing: type(of: error))
                log.error("diagnostic launch: reprocess failed \(kind, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            // Which minutes steps ran and how long each took, plus whether the GPU was allowed (content-free).
            let timings = await services.pipeline.stageTimings().logDescription
            log.notice("diagnostic launch: \(timings, privacy: .public) gpu=\(ComputeEnvironment.gpuAvailable, privacy: .public)")
        }
    }
}
