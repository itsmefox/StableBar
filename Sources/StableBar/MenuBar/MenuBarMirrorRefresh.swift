import Foundation

/// When the menu bar mirror copies its live items, and which copies show. One copy runs at a time, and a copy started
/// for items that changed before it finished is dropped. A live item that a copy misses, as when a capture or an
/// Accessibility read fails for a moment, keeps its last copy for a while instead of turning back into its icon.
struct MenuBarMirrorRefresh: StateMachine {
    enum Mode: Equatable {
        case off
        case waiting
        case copying
        /// A copy runs for items no longer live; `live` says whether others are.
        case discarding(live: Bool)
    }

    /// What one copy found, by `MenuBarItem.key`.
    struct Copy: Equatable {
        /// The live items in the menu bar.
        var live: Set<String> = []
        var images: [String: MenuBarItemImage] = [:]
        /// Items macOS doesn't draw: folded behind the overflow button, or blank in a capture that holds the others.
        var undrawn: Set<String> = []
    }

    enum Event: Equatable {
        case itemsChanged(live: Bool)
        /// The timer fired or the items just turned live.
        case due(displayAwake: Bool)
        case copied(Copy, at: Date)
    }

    enum Effect: Equatable {
        /// Starts the timer over, then sends `due` now and on each tick.
        case startTimer
        case stopTimer
        case clearImages
        /// Copies the items, then sends `copied`.
        case copy
        /// Shows `images`.
        case publish
    }

    /// Outlasts the wait for MenuBarAgent's windows to be listed again after a capture fails. A copy no later one has
    /// updated for longer is too old to show as the item's current state.
    static let keptFor: TimeInterval = 15

    private(set) var mode = Mode.off
    private var copies: [String: (image: MenuBarItemImage, copiedAt: Date)] = [:]

    /// The copies to show, by `MenuBarItem.key`.
    var images: [String: MenuBarItemImage] { copies.mapValues(\.image) }

    /// Whether the running copy is still for the live items, so its captures are still worth taking.
    var copiesCurrentItems: Bool { mode == .copying }

    mutating func handle(_ event: Event) -> [Effect] {
        if case .itemsChanged(live: false) = event { copies = [:] }
        switch (event, mode) {
        case let (.itemsChanged(live), .copying), let (.itemsChanged(live), .discarding):
            mode = .discarding(live: live)
            return live ? [.startTimer] : [.stopTimer, .clearImages]
        case let (.itemsChanged(live), _):
            mode = live ? .waiting : .off
            return live ? [.startTimer] : [.stopTimer, .clearImages]
        case (.due(displayAwake: true), .waiting):
            mode = .copying
            return [.copy]
        case let (.copied(copy, now), .copying):
            mode = .waiting
            copies = copies.filter { key, kept in
                copy.live.contains(key) && !copy.undrawn.contains(key) && now.timeIntervalSince(kept.copiedAt) < Self.keptFor
            }
            for (key, image) in copy.images { copies[key] = (image, now) }
            return [.publish]
        case let (.copied, .discarding(live)):
            mode = live ? .waiting : .off
            return []
        default:
            return []
        }
    }
}
