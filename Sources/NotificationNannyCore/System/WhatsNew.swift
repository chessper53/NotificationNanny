import Foundation

/// The release lines shown once after an update, keyed by version. Each line is a localization
/// key; a version without an entry shows no card.
package enum WhatsNew {
    package static let notes: [String: [String]] = [
        "8.0.7": release807,
        // A fix for 8.0.7 only; most updates skip 8.0.7, so its card shows again.
        "8.0.8": release807,
    ]

    private static let release807 = [
        "Exception groups can match words in a notification.",
        "Banners from different groups keep their own spots.",
        "Background colours show as picked, from glassy to exact.",
    ]

    package static func releaseNotesURL(for version: String) -> URL {
        URL(string: "https://github.com/chessper53/NotificationNanny/releases/tag/v\(version)")!
    }

    package static let repositoryURL = URL(string: "https://github.com/chessper53/NotificationNanny")!
}

/// Which version's card is still owed. State, not a setting, so it stays out of backups.
package struct WhatsNewStore {
    package enum Key {
        package static let lastSeenVersion = "whatsNewLastSeenVersion"
        package static let pendingVersion = "whatsNewPendingVersion"
    }

    let defaults: UserDefaults

    package init(defaults: UserDefaults) { self.defaults = defaults }

    /// Called at launch. A first install only records its version; an upgrade owes a card.
    package func noteLaunch(version: String) {
        let lastSeen = defaults.string(forKey: Key.lastSeenVersion)
        guard lastSeen != version else { return }
        defaults.set(version, forKey: Key.lastSeenVersion)
        if let lastSeen, AppVersion.isNewer(version, than: lastSeen) {
            defaults.set(version, forKey: Key.pendingVersion)
        }
    }

    /// The version whose card shows now, if any. Reading saves nothing.
    package func cardVersion(running: String, notes: [String: [String]] = WhatsNew.notes) -> String? {
        guard defaults.string(forKey: Key.pendingVersion) == running, notes[running] != nil else { return nil }
        return running
    }

    /// Hides the card until the next version.
    package func close() {
        defaults.removeObject(forKey: Key.pendingVersion)
    }
}

/// The card's visibility for Settings.
@MainActor
package final class WhatsNewModel: ObservableObject {
    package static let shared: WhatsNewModel = AppVersion.isUserRun
        ? WhatsNewModel(store: WhatsNewStore(defaults: .standard), running: AppVersion.running)
        : WhatsNewModel(store: nil, running: nil)

    @Published package private(set) var version: String?

    private let store: WhatsNewStore?
    private let running: String?
    private let notes: [String: [String]]

    package init(store: WhatsNewStore?, running: String?, notes: [String: [String]] = WhatsNew.notes) {
        self.store = store
        self.running = running
        self.notes = notes
        refresh()
    }

    package var lines: [String] { version.flatMap { notes[$0] } ?? [] }

    package func noteLaunch() {
        guard let store, let running else { return }
        store.noteLaunch(version: running)
        refresh()
    }

    package func close() {
        store?.close()
        version = nil
    }

    private func refresh() {
        guard let store, let running else { version = nil; return }
        version = store.cardVersion(running: running, notes: notes)
    }
}
