import AppKit
@preconcurrency import ApplicationServices
import Combine

/// One self check in progress.
@MainActor
final class SelfCheckRun {
    let trigger: SelfCheck.Trigger
    let title: String
    /// Unique text at the end of the body, so no other notification is taken for this one.
    let marker: String
    let identifier: String
    /// Set once the notification is posted, so a permission prompt doesn't use up the time.
    var deadline: Date?
    let completion: @MainActor (SelfCheckResult) -> Void
    var bannersAllowed: Bool?
    var sawPause = false
    var best = SelfCheck.Observation()
    var bestProgress = -1
    var passes = 0
    var bannerID: String?
    var customBanner = false

    init(trigger: SelfCheck.Trigger, title: String, marker: String, identifier: String,
         completion: @escaping @MainActor (SelfCheckResult) -> Void) {
        self.trigger = trigger
        self.title = title
        self.marker = marker
        self.identifier = identifier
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
            isPausedByEnvironment: { [weak self] in self?.isPausedByEnvironment() ?? false },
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
        check.watch(workspace.publisher(for: NSWorkspace.screensDidWakeNotification), fresh: true)
        check.watch(workspace.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification), fresh: true)
        check.watch(DistributedNotificationCenter.default()
            .publisher(for: Notification.Name("com.apple.screenIsUnlocked")), fresh: true)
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
        let marker = String(format: loc.string("(check %@)"), SelfCheck.makeToken())
        // Reserved before posting so the banner is known on arrival; it expires once posted.
        guard selfCheckRun == nil, beginTest(title: marker, for: nil) else {
            logger.log("Self check waiting for a test notification to finish", tag: "SelfCheck")
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.selfCheckBusyRetry) { [weak self] in
                self?.runSelfCheck(trigger: trigger, completion: completion)
            }
            return
        }
        let text = trigger == .osUpdate
            ? loc.string("macOS was updated. This checks that your banners still work.")
            : loc.string("This checks that your banners still work.")
        let run = SelfCheckRun(trigger: trigger, title: title, marker: marker,
                               identifier: "selfcheck.\(UUID().uuidString)", completion: completion)
        run.customBanner = settings?.shouldUseCustomBanner(forGroupID: nil) ?? false
        selfCheckRun = run
        Task { @MainActor [weak self] in
            // An automatic check never asks for permission and never posts through Script Editor.
            let route = await TestNotification.send(title: title, body: "\(text) \(marker)",
                                                    identifier: run.identifier,
                                                    askPermission: trigger == .manual,
                                                    allowScript: trigger == .manual)
            guard let self, self.selfCheckRun === run else { return }
            switch route {
            case .notSent:
                self.finishSelfCheck(run, outcome: .inconclusive(.notificationsNotAllowed))
                return
            case .notificationCenter(let shows): run.bannersAllowed = shows
            case .script: run.bannersAllowed = false
            }
            run.deadline = Date().addingTimeInterval(SelfCheck.timeout)
            self.expireTest(after: SelfCheck.timeout + 2)
            self.pollSelfCheck()
        }
    }

    private func pollSelfCheck() {
        guard let run = selfCheckRun else { return }
        if isPausedByEnvironment() { run.sawPause = true }
        let seen = observeSelfCheckBanner(run)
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
        if run.passes >= 2 || run.deadline.map({ Date() >= $0 }) == true {
            finishSelfCheck(run)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.selfCheckPollInterval) { [weak self] in
            self?.pollSelfCheck()
        }
    }

    private func finishSelfCheck(_ run: SelfCheckRun, outcome forced: SelfCheck.Outcome? = nil) {
        selfCheckRun = nil
        let paused = run.sawPause || isPausedByEnvironment()
        let outcome = forced ?? SelfCheck.evaluate(run.best, expectedTitle: run.title,
                                                   bannersAllowed: run.bannersAllowed, pausedByEnvironment: paused)
        // Only the banner this check posted is closed, never a stack it collapsed into; otherwise
        // it expires by itself.
        if let id = run.bannerID { _ = closeBanner(id: id, reason: "Self check finished", allowClearAll: false) }
        TestNotification.removeDelivered(identifier: run.identifier)
        endTest()
        let os = OSRelease.current
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        run.completion(SelfCheckResult(outcome: outcome, os: os, appVersion: version, date: Date(),
                                       trigger: run.trigger, customBanner: run.customBanner))
    }

    /// What the engine sees of the check's banner right now; no placement happens here.
    private func observeSelfCheckBanner(_ run: SelfCheckRun) -> (observation: SelfCheck.Observation, id: String?) {
        guard let ncApp else { return (SelfCheck.Observation(), nil) }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ncApp, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return (SelfCheck.Observation(), nil) }
        for window in windows {
            for banner in resolver.findBannerElements(in: window) {
                guard let description = banner.stringAttribute("AXAttributedDescription"),
                      description.contains(run.marker) else { continue }
                let content = extractBannerContent(from: banner, knownAppName: nil)
                let sender = content?.appName ?? AppNameResolver.appName(fromDescription: description, title: nil)
                guard SelfCheck.isOwnBanner(description: description, sender: sender, title: run.title,
                                            marker: run.marker, senders: Self.selfCheckSenders) else { continue }
                var o = SelfCheck.Observation(sawBanner: true)
                o.panelOpen = isNCPanelOpen(window)
                if let content {
                    o.appName = content.appName
                    o.title = content.title.isEmpty ? nil : content.title
                }
                if let p = banner.point(), let s = banner.size() { o.bannerFrame = CGRect(origin: p, size: s) }
                let id = banner.identifier
                // A host whose banners are drawn as overlays stays parked, the test's included.
                if settings?.shouldUseCustomBanner(forGroupID: nil) == true
                    || targetOrigin(for: window, stackIndex: 0).map({ hostNeedsOverlays(window, screen: $0.screen) }) == true {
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

    /// The apps a self check banner can come from: this app, or Script Editor for the fallback.
    private static let selfCheckSenders: [String] = {
        var names = ["NotificationNanny", "Script Editor"]
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let name = Bundle.main.object(forInfoDictionaryKey: key) as? String { names.append(name) }
        }
        let editor = "/System/Applications/Utilities/Script Editor.app"
        if FileManager.default.fileExists(atPath: editor) {
            names.append(FileManager.default.displayName(atPath: editor))
        }
        return names
    }()

    /// Where the engine means the window's pile of banners to be, as one AX rectangle.
    private func expectedSelfCheckFrame(in window: AXUIElement) -> CGRect? {
        guard let base = targetOrigin(for: window, stackIndex: 0) else { return nil }
        let index = stackIndex(for: window, baseTarget: base)
        guard let t = index == 0 ? base : targetOrigin(for: window, stackIndex: index) else { return nil }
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
