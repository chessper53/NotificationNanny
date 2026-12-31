import AppKit

/// When the next automatic update check is due.
package enum UpdateSchedule {
    package static let interval: TimeInterval = 7 * 24 * 60 * 60

    package static func isDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        // A clock set back past the last check counts as due, so a wrong date can't stop checks.
        return now.timeIntervalSince(lastCheck) >= interval || now < lastCheck
    }

    package static func nextCheck(lastCheck: Date?, now: Date) -> Date {
        isDue(lastCheck: lastCheck, now: now) ? now : lastCheck!.addingTimeInterval(interval)
    }

    /// The version to offer, or nil while the running version is as new as the newest known one.
    package static func newerVersion(known: String?, running: String?) -> String? {
        guard let known, let running, AppVersion.isNewer(known, than: running) else { return nil }
        return known
    }
}

/// Update check bookkeeping. State, not a setting, so it stays out of backups.
package struct UpdateStore {
    package enum Key {
        package static let lastCheck = "updateLastCheck"
        package static let newestKnown = "updateNewestKnownVersion"
    }

    let defaults: UserDefaults

    package init(defaults: UserDefaults) { self.defaults = defaults }

    package var lastCheck: Date? {
        get { defaults.object(forKey: Key.lastCheck) as? Date }
        nonmutating set { defaults.set(newValue, forKey: Key.lastCheck) }
    }

    package var newestKnown: String? {
        get { defaults.string(forKey: Key.newestKnown) }
        nonmutating set { defaults.set(newValue, forKey: Key.newestKnown) }
    }
}

/// Whether a newer release is known, shared by the menu bar icon and Settings.
@MainActor
package final class UpdateAvailability: ObservableObject {
    package static let shared: UpdateAvailability = AppVersion.isUserRun
        ? UpdateAvailability(store: UpdateStore(defaults: .standard), running: AppVersion.running,
                             fetchLatest: UpdateChecker.fetchLatestVersion)
        : UpdateAvailability(store: nil, running: nil, fetchLatest: { nil })

    @Published package private(set) var newerVersion: String?

    private let store: UpdateStore?
    private let running: String?
    private let fetchLatest: () async -> String?
    private let now: () -> Date
    private var isChecking = false
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?

    /// A nil store makes an inert instance that never fetches or saves anything.
    package init(store: UpdateStore?, running: String?, now: @escaping () -> Date = Date.init,
                 fetchLatest: @escaping () async -> String?) {
        self.store = store
        self.running = running
        self.now = now
        self.fetchLatest = fetchLatest
        newerVersion = UpdateSchedule.newerVersion(known: store?.newestKnown, running: running)
    }

    /// Fetches the latest release. A failed request still counts as the check, so the network is
    /// asked at most once a week by the schedule.
    package func checkNow() async {
        guard let store, running != nil, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let latest = await fetchLatest()
        store.lastCheck = now()
        if let latest { store.newestKnown = latest }
        newerVersion = UpdateSchedule.newerVersion(known: store.newestKnown, running: running)
        scheduleNextCheck()
    }

    package func checkIfDue() async {
        guard let store, UpdateSchedule.isDue(lastCheck: store.lastCheck, now: now()) else { return }
        await checkNow()
    }

    /// Checks now if due, then every interval. Timers stop counting while the Mac sleeps, so wake
    /// checks again.
    package func startSchedule() {
        guard store != nil, wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        Task { await tick() }
    }

    private func tick() async {
        await checkIfDue()
        scheduleNextCheck()
    }

    private func scheduleNextCheck() {
        guard let store, wakeObserver != nil else { return }
        timer?.invalidate()
        let fire = UpdateSchedule.nextCheck(lastCheck: store.lastCheck, now: now())
        let timer = Timer(fire: max(fire, now().addingTimeInterval(60)), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        timer.tolerance = 600
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
