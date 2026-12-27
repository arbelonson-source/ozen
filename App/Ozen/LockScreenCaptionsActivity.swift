import ActivityKit
import Foundation
import OzenKit

/// The Live Activity itself (see `CaptionActivityAttributes`).
///
/// Only the activity's id is kept, and every call on ActivityKit happens in
/// a nonisolated function that looks the activity up by it: an `Activity`
/// isn't `Sendable`, and handing one from the main actor to its own async
/// methods is what strict concurrency checking refuses.
@MainActor
final class LockScreenCaptionsActivity: LockScreenCaptionsDisplaying {
    /// Updates carry a stale date this far ahead, and the lines are sent
    /// again well before it (`LockScreenCaptionsCoordinator`): if iOS closes the app, the lock
    /// screen then says the captions stopped updating instead of showing an
    /// old sentence as if it were just said.
    static let staleAfterSeconds: TimeInterval = 120

    private(set) var lastStartFailure: String?
    /// Each update or end handed to ActivityKit waits for the
    /// one before: sent as separate tasks, a status sent a moment after a
    /// line could arrive first and then be overwritten by the older state
    /// ("Captions stopped" gone again) until the next keep-alive.
    private let queue = LockScreenCaptionActivityQueue(remove: LockScreenCaptionsActivity.end(ids:))

    init() {
        // One left from a previous run (the app was closed while it
        // showed) would sit on the lock screen with that run's last lines.
        // Which ones is read here, before anything can start a new one: read
        // later, in the task, the list could include the one the first
        // `show` just started.
        let leftovers = Activity<CaptionActivityAttributes>.activities.map(\.id)
        guard !leftovers.isEmpty else { return }
        queue.enqueue { await Self.end(ids: leftovers) }
    }

    var isAllowedBySystem: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    @discardableResult
    func show(_ content: LockScreenCaptionContent, mayStart: Bool) -> Bool {
        let state = CaptionActivityAttributes.ContentState(
            lines: zip(content.lines, content.speakerLabels).map { line, label in
                CaptionActivityAttributes.ContentState.Line(speaker: line.speaker, text: line.text, isFinal: line.isFinal, sameSpeakerAsAbove: line.sameSpeakerAsAbove, label: label)
            },
            status: content.status,
            ageNote: content.ageNote,
            large: content.textSize == .large,
            english: Localization.language == .english,
            appName: tr("אוזן", "Ozen"),
            listening: tr("מאזינה…", "Listening…"),
            notUpdating: tr("הכתוביות לא מתעדכנות. פתחו את אוזן.", "Captions aren’t updating. Open Ozen."),
            appRightToLeft: content.language.isRightToLeft
        )
        let staleDate = Date().addingTimeInterval(Self.staleAfterSeconds)
        if let activityID = queue.activityID, Self.isRunning(id: activityID) {
            queue.enqueue {
                await Self.update(id: activityID, state: state, staleDate: staleDate)
            }
            return true
        }
        // Ended by iOS (they last eight hours) or swiped away. iOS can keep
        // an ended one on the lock screen for hours with its last lines, so
        // it is kept track of until a new one replaces it or `end` is
        // called, and then taken off.
        guard mayStart, isAllowedBySystem else { return false }
        if queue.activityID != nil { end() }
        do {
            queue.activityID = try Self.start(state: state, staleDate: staleDate)
            return true
        } catch {
            let time = TranscriptHistoryStore.formattedClockTime(
                Date().timeIntervalSince1970,
                utcOffsetSeconds: TimeZone.current.secondsFromGMT()
            )
            lastStartFailure = "\(time) \(error)"
            return false
        }
    }

    func end() {
        queue.end()
    }

    func endForTermination() {
        queue.endForTermination()
    }

    private nonisolated static func isRunning(id: String) -> Bool {
        Activity<CaptionActivityAttributes>.activities.contains {
            $0.id == id && ($0.activityState == .active || $0.activityState == .stale)
        }
    }

    private nonisolated static func start(state: CaptionActivityAttributes.ContentState, staleDate: Date) throws -> String {
        let content = ActivityContent(state: state, staleDate: staleDate)
        return try Activity.request(attributes: CaptionActivityAttributes(), content: content, pushType: nil).id
    }

    private nonisolated static func update(id: String, state: CaptionActivityAttributes.ContentState, staleDate: Date) async {
        guard let activity = Activity<CaptionActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.update(ActivityContent(state: state, staleDate: staleDate))
    }

    /// Ends the activities with these ids.
    private nonisolated static func end(ids: [String]) async {
        for activity in Activity<CaptionActivityAttributes>.activities where ids.contains(activity.id) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
