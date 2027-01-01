import Combine
import Foundation

/// Decides when the self check runs and keeps its last result.
/// An automatic check runs once per macOS change, with at most one retry, and waits for a moment
/// the app is on, not snoozed or paused, allowed Accessibility, attached to Notification Center
/// and the screen is awake.
@MainActor
package final class SelfCheckController: ObservableObject {
    package struct Environment {
        var isEnabled: () -> Bool
        /// Whether the check runs by itself after a macOS update.
        var runsAfterUpdates: () -> Bool
        var isSnoozed: () -> Bool
        var hasAccessibility: () -> Bool
        var isAttached: () -> Bool
        var screenAsleepOrLocked: () -> Bool
        var isPausedByEnvironment: () -> Bool
        var currentOS: () -> OSRelease
        var appVersion: () -> String
        var schedule: (TimeInterval, @escaping @MainActor () -> Void) -> Void
        var run: (SelfCheck.Trigger, @escaping @MainActor (SelfCheckResult) -> Void) -> Void
    }

    @Published package private(set) var lastResult: SelfCheckResult?
    @Published package private(set) var isRunning = false

    private let store: SelfCheckStore
    private let env: Environment
    private let logger: NannyLogger
    /// An automatic check is due in this session.
    private(set) var isDue = false
    private(set) var isScheduled = false
    private var loggedBlocker: SelfCheck.Blocker?
    /// A retry waits for a wake, an unlock or the next launch, so a settings change while a
    /// Focus is still on can't use it up.
    private var waitsForFreshStart = false
    private var cancellables = Set<AnyCancellable>()

    init(store: SelfCheckStore, environment: Environment, logger: NannyLogger) {
        self.store = store
        self.env = environment
        self.logger = logger
        lastResult = store.lastResult
    }

    /// Records the macOS release and schedules a check if it changed since the last launch.
    package func launch() {
        let os = env.currentOS()
        isDue = store.noteLaunch(on: os)
        guard isDue else { return }
        guard env.runsAfterUpdates() else {
            // Turned off: this update goes unchecked, and turning it on waits for the next one.
            isDue = false
            store.pending = false
            logger.log("macOS changed to \(os.version) (\(os.build)); the automatic self check is off", tag: "SelfCheck")
            return
        }
        logger.log("macOS changed to \(os.version) (\(os.build)): a self check is due", tag: "SelfCheck")
        considerAutomaticCheck()
    }

    /// Something changed that may let a waiting automatic check run; `fresh` for a wake or an
    /// unlock.
    package func opportunity(fresh: Bool = false) {
        if fresh { waitsForFreshStart = false }
        considerAutomaticCheck()
    }

    /// Calls `opportunity` whenever `publisher` fires.
    package func watch<P: Publisher>(_ publisher: P, fresh: Bool = false) where P.Failure == Never {
        publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.opportunity(fresh: fresh) }
            .store(in: &cancellables)
    }

    package var blocker: SelfCheck.Blocker? {
        SelfCheck.blocker(enabled: env.isEnabled(), snoozed: env.isSnoozed(),
                          accessibility: env.hasAccessibility(),
                          screenAsleepOrLocked: env.screenAsleepOrLocked(),
                          pausedByEnvironment: env.isPausedByEnvironment())
    }

    /// Runs a check now; returns why it couldn't start, or nil.
    @discardableResult
    package func runNow() -> SelfCheck.Blocker? {
        if let blocker { return blocker }
        guard !isRunning else { return nil }
        start(.manual)
        return nil
    }

    /// A failure the menu should warn about: this macOS build, this app version.
    package var warning: SelfCheckResult? {
        SelfCheck.showsWarning(lastResult, os: env.currentOS(), appVersion: env.appVersion()) ? lastResult : nil
    }

    private func considerAutomaticCheck() {
        guard isDue, env.runsAfterUpdates(), !isScheduled, !isRunning, !waitsForFreshStart else { return }
        if let blocker {
            if loggedBlocker != blocker {
                loggedBlocker = blocker
                logger.log("Self check waiting: \(blocker.rawValue)", tag: "SelfCheck")
            }
            return
        }
        guard env.isAttached() else { return }
        isScheduled = true
        env.schedule(SelfCheck.launchDelay) { [weak self] in
            guard let self else { return }
            self.isScheduled = false
            // Conditions may have changed during the delay; the next opportunity tries again.
            guard self.isDue, self.env.runsAfterUpdates(), self.blocker == nil, self.env.isAttached(),
                  !self.isRunning else { return }
            self.start(.osUpdate)
        }
    }

    /// Makes the automatic check due again after a run that proved nothing, at most once.
    private func rearm() {
        guard !store.rearmed else { return }
        store.rearmed = true
        armAgain()
    }

    /// Due again from the next opportunity on, such as a wake, an unlock or the next launch.
    private func armAgain() {
        isDue = true
        store.pending = true
        logger.log("Self check will run again at the next opportunity", tag: "SelfCheck")
    }

    private func start(_ trigger: SelfCheck.Trigger) {
        isRunning = true
        if trigger == .osUpdate {
            // Cleared before the result so a crash during the check can't make it run on every
            // launch.
            isDue = false
            store.pending = false
        }
        logger.log("Self check started (\(trigger.rawValue))", tag: "SelfCheck")
        env.run(trigger) { [weak self] result in
            guard let self else { return }
            self.isRunning = false
            var result = result
            if case .failed = result.outcome, let blocker = self.blocker {
                // Turned off, snoozed or locked during the check: the failure says nothing.
                self.logger.log("Self check discarded: \(blocker.rawValue) during the check", tag: "SelfCheck")
                if trigger == .osUpdate { self.rearm() }
                return
            }
            switch (trigger, result.outcome) {
            case (.osUpdate, .failed(.sawBanner)) where !self.store.missRetried:
                // A Focus hides the banner without a trace, so only a second miss counts.
                self.store.missRetried = true
                result.outcome = .inconclusive(.bannerMissed)
                self.armAgain()
                self.waitsForFreshStart = true
            case (.osUpdate, .inconclusive(.screenSharing)):
                self.rearm()
            case (.manual, .passed), (.manual, .inconclusive):
                self.isDue = false
                self.store.pending = false
            default:
                break
            }
            self.lastResult = result
            self.store.lastResult = result
            let failed: Bool
            if case .failed = result.outcome { failed = true } else { failed = false }
            self.logger.log("Self check \(result.summary)", level: failed ? .warn : .info, tag: "SelfCheck")
        }
    }
}
