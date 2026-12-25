import ActivityKit
import Foundation

/// Shared between the main app target and the RelocLiveActivity widget
/// extension target. This file is compiled into both targets (see
/// `project.yml`); it must not reference anything that only exists in one
/// of them.
///
/// No App Group is used on purpose: free (SideStore/AltStore) signing has
/// trouble with App Group entitlements, and everything the island needs
/// fits in `ContentState`. Status strings are localized by the main app
/// before being sent, so the extension needs no localization bundle.
@available(iOS 16.1, *)
public struct RelocActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// True only when the simulated location is confirmed effective
        /// (`InjectionPhase.activeConfirmed`). Drives green vs. yellow.
        public var isEffective: Bool
        /// Full status text for the expanded island / lock screen banner,
        /// already localized by the main app (e.g. "定位生效中").
        public var statusText: String
        /// Short status text for the compact island trailing slot
        /// (e.g. "生效" / "未生效"), already localized.
        public var shortText: String
        /// Text shown instead of `statusText` once the activity goes stale
        /// (heartbeat missed), already localized (e.g. "状态过期 · 未生效").
        public var staleText: String
        /// When the main app last pushed this state. The activity's
        /// `staleDate` is derived from this (+90s heartbeat window).
        public var updatedAt: Date

        public init(
            isEffective: Bool,
            statusText: String,
            shortText: String,
            staleText: String,
            updatedAt: Date
        ) {
            self.isEffective = isEffective
            self.statusText = statusText
            self.shortText = shortText
            self.staleText = staleText
            self.updatedAt = updatedAt
        }
    }

    /// Static, human-readable session label shown in the expanded island.
    public var sessionName: String

    public init(sessionName: String = "Reloc") {
        self.sessionName = sessionName
    }
}
