import AppKit
@preconcurrency import ApplicationServices
import Combine

/// One self check in progress.
@MainActor
final class SelfCheckRun {
    let trigger: SelfCheck.Trigger
    let title: String
    let identifier: String
    let deadline: Date
    let completion: @MainActor (SelfCheckResult) -> Void
    var bannersAllowed: Bool?
    var best = SelfCheck.Observation()
    var bestProgress = -1
    var passes = 0
    var bannerID: String?
    var customBanner = false

    init(trigger: SelfCheck.Trigger, title: String, identifier: String, deadline: Date,
         completion: @escaping @MainActor (SelfCheckResult) -> Void) {
        self.trigger = trigger
        self.title = title
        self.identifier = identifier
        self.deadline = deadline
        self.completion = completion
    }
}

extension NotificationRepositioner {
    private static let selfCheckPollInterval: Double = 0.4
    /// A user test still holding the test state ends within this.
    private static let selfCheckBusyRetry: Double = 6

    func makeSelfCheckController() -> SelfCheckController {
        let env = SelfCheckController.Environment(
            isEnabled: { [weak self] in self?.settings?.isEnabled ?? false },
            isSnoozed: { [weak self] in
                guard let s = self?.settings else { return false }
                return s.isEnabled && !s.isActive
            },
            hasAccessibility: { [weak self] in self?.hasAccessibilityPermission ?? false },
            isAttached: { [weak self] in self?.isObserving ?? false },
            screenAsleepOrLocked: { Self.screenAsleepOrLocked() },
            currentOS: { OSRelease.current },
            appVersion: { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown" },
            schedule: { delay, work in
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
            },
            run: { [weak self] trigger, completion in self?.runSelfCheck(trigger: trigger, completion: completion) }
        )
        return SelfCheckController(store: SelfCheckStore(defaults: .standard), environment: env, logger: logger)
    }

    /// Starts the automatic check after a macOS change and watches for a moment it can run.
    package func startSelfCheckAfterLaunch() {
        let check = selfCheck
        if let settings { check.watch(settings.settingsDidChange) }
        check.watch($isObserving.removeDuplicates())
        check.watch($hasAccessibilityPermission.removeDuplicates())
        let workspace = NSWorkspace.shared.notificationCenter
        check.watch(workspace.publisher(for: NSWorkspace.screensDidWakeNotification))
        check.watch(workspace.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification))
        check.watch(DistributedNotificationCenter.default()
            .publisher(for: Notification.Name("com.apple.screenIsUnlocked")))
        check.launch()
    }

    static func screenAsleepOrLocked() -> Bool {
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return true }
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if session["CGSSessionScreenIsLocked"] as? Bool == true { return true }
        return session[kCGSessionOnConsoleKey as String] as? Bool == false
    }

    func runSelfCheck(trigger: SelfCheck.Trigger, completion: @escaping @MainActor (SelfCheckResult) -> Void) {
        let loc = LocalizationManager.shared
        let title = loc.string("NotificationNanny check")
        guard selfCheckRun == nil, beginTest(title: title, for: SelfCheck.timeout + 2) else {
            logger.log("Self check waiting for a test notification to finish", tag: "SelfCheck")
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.selfCheckBusyRetry) { [weak self] in
                self?.runSelfCheck(trigger: trigger, completion: completion)
            }
            return
        }
        let body = trigger == .osUpdate
            ? loc.string("macOS was updated. This checks that your banners still work.")
            : loc.string("This checks that your banners still work.")
        let run = SelfCheckRun(trigger: trigger, title: title, identifier: "selfcheck.\(UUID().uuidString)",
                               deadline: Date().addingTimeInterval(SelfCheck.timeout), completion: completion)
        run.customBanner = settings?.shouldUseCustomBanner(forGroupID: nil) ?? false
        selfCheckRun = run
        Task { @MainActor [weak self] in
            // An automatic check never asks for notification permission.
            let route = await TestNotification.send(title: title, body: body, identifier: run.identifier,
                                                    askPermission: trigger == .manual)
            if case .notificationCenter(let shows) = route { run.bannersAllowed = shows } else { run.bannersAllowed = false }
            self?.pollSelfCheck()
        }
    }

    private func pollSelfCheck() {
        guard let run = selfCheckRun else { return }
        let seen = observeSelfCheckBanner(title: run.title)
        if let id = seen.id { run.bannerID = id }
        let o = seen.observation
        if o.sawBanner { run.customBanner = o.handling == .custom }
        let progress = SelfCheck.progress(o, expectedTitle: run.title)
        if progress >= run.bestProgress {
            run.best = o
            run.bestProgress = progress
        }
        let outcome = SelfCheck.evaluate(o, expectedTitle: run.title, bannersAllowed: run.bannersAllowed)
        run.passes = outcome == .passed ? run.passes + 1 : 0
        // Two passing polls in a row, so a banner still gliding into place isn't counted early.
        if run.passes >= 2 || Date() >= run.deadline {
            finishSelfCheck(run)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.selfCheckPollInterval) { [weak self] in
            self?.pollSelfCheck()
        }
    }

    private func finishSelfCheck(_ run: SelfCheckRun) {
        selfCheckRun = nil
        let outcome = SelfCheck.evaluate(run.best, expectedTitle: run.title, bannersAllowed: run.bannersAllowed)
        // Only the banner this check posted, found by its title, is ever closed.
        if let id = run.bannerID { _ = closeBanner(id: id, reason: "Self check finished") }
        TestNotification.removeDelivered(identifier: run.identifier)
        endTest()
        let os = OSRelease.current
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        run.completion(SelfCheckResult(outcome: outcome, os: os, appVersion: version, date: Date(),
                                       trigger: run.trigger, customBanner: run.customBanner))
    }

    /// What the engine sees of the check's banner right now; no placement happens here.
    private func observeSelfCheckBanner(title: String) -> (observation: SelfCheck.Observation, id: String?) {
        guard let ncApp else { return (SelfCheck.Observation(), nil) }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ncApp, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return (SelfCheck.Observation(), nil) }
        for window in windows {
            for banner in resolver.findBannerElements(in: window) {
                guard banner.stringAttribute("AXAttributedDescription")?.contains(title) == true else { continue }
                var o = SelfCheck.Observation(sawBanner: true)
                o.panelOpen = isNCPanelOpen(window)
                if let content = extractBannerContent(from: banner, knownAppName: nil) {
                    o.appName = content.appName
                    o.title = content.title.isEmpty ? nil : content.title
                }
                if let p = banner.point(), let s = banner.size() { o.bannerFrame = CGRect(origin: p, size: s) }
                let id = banner.identifier
                // A host with a hidden banner stays parked, so the test is drawn as an overlay.
                if settings?.shouldUseCustomBanner(forGroupID: nil) == true || hostsHiddenBanner(window) {
                    o.handling = .custom
                    o.overlayShown = id.map { customBannerManager.isActive(key: overlayKey($0)) } == true
                        || customBannerManager.isActive(key: CFHash(window))
                } else if !o.panelOpen {
                    o.handling = .move(expected: expectedSelfCheckFrame(in: window))
                }
                return (o, id)
            }
        }
        return (SelfCheck.Observation(), nil)
    }

    /// Where the engine means the window's pile of banners to be, as one AX rectangle.
    private func expectedSelfCheckFrame(in window: AXUIElement) -> CGRect? {
        guard let t = targetOrigin(for: window, stackIndex: 0) else { return nil }
        let top = CGPoint(x: t.windowOrigin.x + t.bannerOffsetInWindow.x,
                          y: t.windowOrigin.y + t.bannerOffsetInWindow.y)
        let frames = banners(in: window).compactMap { ref -> CGRect? in
            guard let p = ref.element.point(), let s = ref.element.size(), s.height <= Self.maxBannerHeight
            else { return nil }
            return CGRect(origin: p, size: s)
        }
        var height = t.bannerSize.height
        if let low = frames.map(\.maxY).max(), let high = frames.map(\.minY).min() {
            height = max(height, low - high)
        }
        return CGRect(origin: top, size: CGSize(width: t.bannerSize.width, height: height))
    }
}
