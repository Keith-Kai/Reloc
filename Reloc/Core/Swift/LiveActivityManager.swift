import ActivityKit
import Foundation
import UIKit

/// Owns the location-status Live Activity (Dynamic Island + lock screen).
///
/// Design notes:
/// - No App Group: all state travels in `ContentState`, which keeps
///   free SideStore/AltStore signing viable.
/// - A Live Activity can only be *started* while the app is in the
///   foreground (local `Activity.request`). If a session starts in the
///   background (e.g. via a Shortcut), `pendingStart` is set and the
///   activity is started on the next foregrounding via `sync(...)`,
///   which `RelocApp` calls on `scenePhase == .active`. Updates and
///   ending work from the background.
/// - Heartbeat: while a session runs, the current state is re-pushed
///   every `heartbeatInterval` seconds with a fresh `staleDate`
///   (`now + staleWindow`). If the process is suspended and heartbeats
///   stop, the system marks the activity stale and the widget renders
///   yellow ("状态过期 · 未生效") instead of a stale green. Reloc's
///   location+audio background modes and `BackgroundKeepAlive` normally
///   keep the process alive, so the `Task.sleep` loop keeps ticking;
///   when it cannot, staleness is the safety net, by design.
/// - Update budget: state changes push immediately; heartbeats at 40s
///   intervals are well inside ActivityKit's budget, especially with
///   `NSSupportsLiveActivitiesFrequentUpdates` declared. Identical
///   states (ignoring `updatedAt`) are de-duplicated.
@available(iOS 16.1, *)
@MainActor
public final class LiveActivityManager {
    public static let shared = LiveActivityManager()

    /// Seconds after the last push at which the island turns yellow.
    public static let staleWindow: TimeInterval = 90
    /// Heartbeat re-push interval while a session is running.
    public static let heartbeatInterval: TimeInterval = 40

    private var activity: Activity<RelocActivityAttributes>?
    private var lastPushedState: RelocActivityAttributes.ContentState?
    private var heartbeatTask: Task<Void, Never>?
    /// A session is running and wants an activity, but we could not start
    /// one yet (app was in the background, or activities were disabled).
    private var pendingStart = false

    private init() {}

    public var areActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    /// Single entry point driven by `RelocViewModel`. Pass the desired
    /// state for a running session, or `nil` when no session is running
    /// (idle / stopped / feature toggled off) to end the activity.
    public func sync(desiredState: RelocActivityAttributes.ContentState?) {
        guard let desiredState else {
            pendingStart = false
            endActivity()
            return
        }

        guard areActivitiesEnabled else {
            // User turned Live Activities off for Reloc in system
            // Settings. Remember the intent so re-enabling + foreground
            // picks it up; do not spam failed requests meanwhile.
            pendingStart = true
            stopHeartbeat()
            return
        }

        if let existing = currentActivity() {
            pendingStart = false
            push(state: desiredState, to: existing, force: false)
            startHeartbeatIfNeeded()
            return
        }

        // No activity yet: starting requires the foreground.
        guard UIApplication.shared.applicationState == .active else {
            pendingStart = true
            return
        }
        startActivity(with: desiredState)
    }

    /// Re-attempt a deferred start. Called when the app becomes active;
    /// `desiredState` is the view model's current mapping (nil = idle).
    public func retryPendingStart(desiredState: RelocActivityAttributes.ContentState?) {
        guard pendingStart else {
            // Still sync once on foreground so a state that changed while
            // suspended is reflected immediately.
            sync(desiredState: desiredState)
            return
        }
        sync(desiredState: desiredState)
    }

    // MARK: - Activity lifecycle

    private func currentActivity() -> Activity<RelocActivityAttributes>? {
        if let activity {
            return activity
        }
        // Reuse an activity started by a previous process run (e.g. the
        // app was relaunched while the island was still up) and end any
        // duplicates so exactly one island remains.
        let existing = Activity<RelocActivityAttributes>.activities
        guard let first = existing.first else { return nil }
        activity = first
        for extra in existing.dropFirst() {
            Task { await Self.end(extra) }
        }
        return first
    }

    private func startActivity(with state: RelocActivityAttributes.ContentState) {
        let attributes = RelocActivityAttributes(sessionName: "Reloc")
        do {
            let started: Activity<RelocActivityAttributes>
            if #available(iOS 16.2, *) {
                started = try Activity.request(
                    attributes: attributes,
                    content: ActivityContent(
                        state: state,
                        staleDate: state.updatedAt.addingTimeInterval(Self.staleWindow)
                    ),
                    pushType: nil
                )
            } else {
                started = try Activity.request(
                    attributes: attributes,
                    contentState: state,
                    pushType: nil
                )
            }
            activity = started
            lastPushedState = state
            pendingStart = false
            startHeartbeatIfNeeded()
        } catch {
            // Most commonly: app not actually foreground, or the user
            // disabled Live Activities between the check and the request.
            // Defer to the next foreground sync instead of failing loudly.
            pendingStart = true
        }
    }

    private func push(
        state: RelocActivityAttributes.ContentState,
        to activity: Activity<RelocActivityAttributes>,
        force: Bool
    ) {
        if !force, let last = lastPushedState, Self.isSameStatus(last, state) {
            return
        }
        lastPushedState = state
        Task {
            if #available(iOS 16.2, *) {
                await activity.update(
                    ActivityContent(
                        state: state,
                        staleDate: state.updatedAt.addingTimeInterval(Self.staleWindow)
                    )
                )
            } else {
                await activity.update(using: state)
            }
        }
    }

    private func endActivity() {
        stopHeartbeat()
        lastPushedState = nil
        let activities = Activity<RelocActivityAttributes>.activities
        activity = nil
        guard !activities.isEmpty else { return }
        // Immediate dismissal: when the session stops, a lingering island
        // (especially a green one) would be misleading. The final state
        // is intentionally not kept on the lock screen.
        Task {
            for item in activities {
                await Self.end(item)
            }
        }
    }

    private static func end(_ activity: Activity<RelocActivityAttributes>) async {
        if #available(iOS 16.2, *) {
            await activity.end(nil, dismissalPolicy: .immediate)
        } else {
            await activity.end(using: nil, dismissalPolicy: .immediate)
        }
    }

    private static func isSameStatus(
        _ lhs: RelocActivityAttributes.ContentState,
        _ rhs: RelocActivityAttributes.ContentState
    ) -> Bool {
        lhs.isEffective == rhs.isEffective
            && lhs.statusText == rhs.statusText
            && lhs.shortText == rhs.shortText
            && lhs.staleText == rhs.staleText
    }

    // MARK: - Heartbeat

    private func startHeartbeatIfNeeded() {
        guard heartbeatTask == nil else { return }
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(
                    nanoseconds: UInt64(Self.heartbeatInterval * 1_000_000_000)
                )
                guard !Task.isCancelled, let self else { return }
                self.heartbeatTick()
            }
        }
    }

    private func stopHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
    }

    private func heartbeatTick() {
        guard let activity = currentActivity(), var state = lastPushedState else {
            stopHeartbeat()
            return
        }
        state.updatedAt = Date()
        push(state: state, to: activity, force: true)
    }
}
