import AppKit
@preconcurrency import ApplicationServices
import Combine
import os

private let log    = Logger(subsystem: "com.notificationnanny", category: "repositioner")
private let axLog  = Logger(subsystem: "com.notificationnanny", category: "ax")

/// NN_TIMING=1 writes AX sweep and snap durations to stderr for performance runs.
private let nnTimingOn = ProcessInfo.processInfo.environment["NN_TIMING"] == "1"
func nnTiming(_ what: String, _ ms: Double) {
    guard nnTimingOn else { return }
    FileHandle.standardError.write(Data("timing: \(what) \(String(format: "%.3f", ms)) ms\n".utf8))
}

@MainActor
final class Debouncer {
    private var pending: DispatchWorkItem?

    func schedule(delay: TimeInterval, action: @escaping () -> Void) {
        pending?.cancel()
        let item = DispatchWorkItem(block: action)
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}

@MainActor
package final class NotificationRepositioner: ObservableObject {
    @Published package private(set) var hasAccessibilityPermission: Bool
    @Published package private(set) var isObserving: Bool = false

    private let permissionMonitor = AccessibilityPermissionMonitor()
    let resolver = AppNameResolver()
    var settings: (any NotificationSettingsProviding)?
    private var cancellables = Set<AnyCancellable>()
    let logger: NannyLogger

    private let axController = AXObserverController()

    private lazy var sounds = NotificationSounds(logger: logger)

    /// Custom Notification Center; see NCPanelTakeover.
    lazy var panelTakeover: NCPanelTakeover = {
        let takeover = NCPanelTakeover(logger: logger)
        takeover.pruneOldNotifications = { [weak self] in self?.settings?.pruneOldNotifications ?? false }
        // A display chosen in Settings; otherwise the one whose clock was clicked.
        takeover.preferredScreen = { [weak self] in
            guard let id = self?.settings?.customNotificationCenterDisplayID, id != 0 else { return nil }
            return NSScreen.screens.first { $0.displayID == id }
        }
        takeover.readOptions = { [weak self] in
            guard let s = self?.settings else { return NCPanelOptions() }
            return NCPanelOptions(appFilter: s.customNotificationCenterAppFilter,
                                  animation: s.customNotificationCenterAnimation,
                                  scale: CGFloat(s.customNotificationCenterScale),
                                  side: s.customNotificationCenterSide,
                                  topOffset: CGFloat(s.customNotificationCenterTopOffset),
                                  xOffset: CGFloat(s.customNotificationCenterXOffset),
                                  widgets: s.customNotificationCenterWidgets,
                                  cover: s.customNotificationCenterCover,
                                  textColor: s.customNotificationCenterOwnText
                                      ? s.customNotificationCenterTextTint?.color : s.effectiveBannerTextColor,
                                  redact: s.redactBannerContent)
        }
        // Banners that came in while the panel was open go where they belong.
        takeover.onEnd = { [weak self] in self?.trackLayoutChange() }
        // Hide custom overlays while active alerts appear in the panel; restore them on the next
        // sweep.
        takeover.onBegin = { [weak self] in
            self?.customBannerManager.dismissAll()
            self?.overlayContent.removeAll()
            self?.customPiles.removeAll()
        }
        // Same as banners unless the panel has its own; its own is one for every row.
        takeover.tint = { [weak self] app in
            guard let s = self?.settings else { return .clear }
            guard s.customNotificationCenterOwnBackground else { return s.effectiveBannerColor(for: app) }
            return s.customNotificationCenterTint?.background ?? .clear
        }
        return takeover
    }()

    private var customNotificationCenterEnabled: Bool {
        guard let settings else { return false }
        return settings.customNotificationCenter && settings.isActive
    }
    var ncApp: AXUIElement? { axController.ncApp }
    var ncPid: pid_t { axController.ncPid }

    package init(logger: NannyLogger? = nil) {
        self.logger = logger ?? .shared
        hasAccessibilityPermission = permissionMonitor.hasPermission
        permissionMonitor.startPollingIfNeeded { [weak self] in
            self?.hasAccessibilityPermission = true
            self?.startObserving()
        }
        registerSleepWakeObservers()
        // Allow lab runs to simulate wake without putting the Mac to sleep.
        if ProcessInfo.processInfo.environment["NN_LAB"] == "1" {
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.notificationnanny.lab.wake"), object: nil, queue: .main
            ) { [weak self] _ in Task { @MainActor [weak self] in self?.handleSystemWake() } }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == "com.apple.notificationcenterui" else { return }
            Task { @MainActor [weak self] in self?.startObserving() }
        }
    }

    package func bind(to settings: any NotificationSettingsProviding) {
        guard self.settings == nil else { return }
        self.settings = settings
        settings.settingsDidChange
            .throttle(for: .milliseconds(16), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in self?.applySettingsChange() }
            .store(in: &cancellables)
        settings.settingsDidChange
            .throttle(for: .milliseconds(16), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in
                guard let self, self.testGroupID != nil, let win = self.testBannerWindow else { return }
                self.snapWindow(win, stackIndex: 0)
            }
            .store(in: &cancellables)
        startObserving()
    }

    func refreshAccessibilityStatus() {
        permissionMonitor.refresh()
        hasAccessibilityPermission = permissionMonitor.hasPermission
    }

    func requestAccessibilityPermission() {
        permissionMonitor.request()
        hasAccessibilityPermission = permissionMonitor.hasPermission
        permissionMonitor.startPollingIfNeeded { [weak self] in
            self?.hasAccessibilityPermission = true
            self?.startObserving()
        }
    }

    func startObserving() {
        guard hasAccessibilityPermission else {
            permissionMonitor.startPollingIfNeeded { [weak self] in
                self?.hasAccessibilityPermission = true
                self?.startObserving()
            }
            return
        }
        teardownObserver()
        sounds.reset()

        guard axController.start(onEvent: { [weak self] element, notification in
            self?.handleAXEvent(element: element, notification: notification)
        }) else {
            logger.log("Observer not started: \(axController.lastStartFailure ?? "unknown"). Trying again every second", level: .warn, tag: "AX")
            startAttachmentWatchdog()
            return
        }
        isObserving = true
        if let ncApp { panelTakeover.attach(ncApp: ncApp, enabled: customNotificationCenterEnabled) }
        iconCache.prewarm()
        logger.log("Observer started — NC PID \(axController.ncPid)", tag: "AX")
        // Which panel check applies here; see isNCPanelOpen. Untested releases report it.
        let panelSignal = ncExpandedState() == .unsupported ? "no AXExpanded, panel found by focus" : "AXExpanded"
        logger.log("Notification Center panel detection: \(panelSignal)", tag: "AX")
        repositionVisibleWindows()
        startAttachmentWatchdog()
    }

    private var attachmentWatchdog: Timer?

    /// Poll the PID because NSWorkspace can miss agent restarts after sleep; also detect pauses
    /// ending.
    private func startAttachmentWatchdog() {
        guard attachmentWatchdog == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkPermissionStillGranted()
                self?.checkObserverAttachment(reason: "watchdog")
                self?.checkPauseLifted()
            }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        attachmentWatchdog = timer
    }

    /// Environment pause state, checked for placement and by the watchdog.
    func isPausedByEnvironment() -> Bool {
        guard let settings else { return false }
        if settings.pauseWhileStreaming, isCapturingThrottled() { return true }
        return false
    }

    private var wasPausedByEnvironment = false

    /// Resweep when screen sharing ends because it raises no AX event.
    private func checkPauseLifted() {
        let paused = isPausedByEnvironment()
        defer { wasPausedByEnvironment = paused }
        guard paused != wasPausedByEnvironment else { return }
        guard !paused else {
            logger.log("Screen sharing started — leaving banners to macOS", tag: "System")
            return
        }
        logger.log("Screen sharing ended — taking over banners already up", tag: "System")
        burstReposition()
    }

    /// Stop AX work when permission is revoked and resume when granted again.
    /// Already parked windows cannot be restored while access is denied.
    private func checkPermissionStillGranted() {
        guard hasAccessibilityPermission, !AXIsProcessTrusted() else { return }
        logger.log("Accessibility was turned off: banners are left to macOS until it is allowed again", level: .warn, tag: "AX")
        customBannerManager.dismissAll()
        teardownObserver()
        permissionMonitor.refresh()
        hasAccessibilityPermission = false
        permissionMonitor.startPollingIfNeeded { [weak self] in
            guard let self else { return }
            self.logger.log("Accessibility allowed again: placing banners again", tag: "AX")
            self.hasAccessibilityPermission = true
            self.startObserving()
        }
    }

    func checkObserverAttachment(reason: String) {
        guard hasAccessibilityPermission else { return }
        let live = axController.currentProcessPid
        guard live > 0, live != axController.ncPid else { return }
        if axController.isObserving {
            logger.log("NC PID changed (\(axController.ncPid) → \(live)), found by \(reason): reattaching", level: .warn, tag: "AX")
        } else {
            logger.log("Not observing yet: trying again (\(reason))", tag: "AX")
        }
        startObserving()
    }

    private func teardownObserver() {
        panelTakeover.stopClockShield()
        axController.stop()
        isObserving = false
        lastSelfSetPositions.removeAll()
        lastRepositionAt.removeAll()
        generation.removeAll()
        overlayContent.removeAll()
        dismissedKeys.removeAll()
        dismissTimers.cancelAll()
        customPiles.removeAll()
        bannerFirstSeen.removeAll()
        bannerAppNames.removeAll()
        bannerWidthsRead.removeAll()
        bannerContentHeights.removeAll()
        stackPresses.removeAll()
        nativePiles.removeAll()
        followTimer?.cancel()
        followTimer = nil
        closedBannerIDs.removeAll()
        expiredBannerIDs.removeAll()
        unreadableBannerSweeps.removeAll()
        loggedSkippedKeys.removeAll()
        resolver.invalidateAll()
        iconCache.invalidateAll()
        customBannerManager.dismissAll()
        logger.log("Observer stopped", tag: "AX")
    }

    func findBannerElement(in el: AXUIElement, depth: Int = 0) -> AXUIElement? {
        resolver.findBannerElement(in: el, depth: depth)
    }

    func appName(for window: AXUIElement) -> String? {
        resolver.appName(for: window)
    }

    private func handleAXEvent(element: AXUIElement, notification: String) {
        axLog.debug("── AX event: \(notification, privacy: .public)")
        axEventsSinceWake += 1

        // First, so the real panel is parked before it shows; see NCPanelTakeover.
        if let ncApp, panelTakeover.handle(notification: notification, ncApp: ncApp,
                                           enabled: customNotificationCenterEnabled) {
            return
        }

        if notification == kAXUIElementDestroyedNotification as String {
            let key = CFHash(element)
            let hadOverlay = customBannerManager.isActive(key: key)
            let wasTrackedBanner = lastSelfSetPositions[key] != nil
            if hadOverlay || wasTrackedBanner {
                logger.log("Window destroyed\(hadOverlay ? " — overlay dismissed" : "")", level: hadOverlay ? .info : .debug, tag: "AX")
            } else {
                axLog.debug("Window destroyed — untracked (widget/chrome churn)")
            }
            resolver.invalidate(key: key)
            lastSelfSetPositions.removeValue(forKey: key)
            lastRepositionAt.removeValue(forKey: key)
            generation.removeValue(forKey: key)
            overlayContent.removeValue(forKey: key)
            dismissedKeys.remove(key)
            dismissCustomPile(key)
            nativePiles.removeValue(forKey: key)
            loggedSkippedKeys.remove(key)
            if let bound = testBannerWindow, CFEqual(bound, element) { testBannerWindow = nil }
            stopScaleHammer()
            customBannerManager.dismiss(key: key)
            scheduleDestroySweep()
            return
        }

        if notification == kAXLayoutChangedNotification as String {
            // Sweep current windows because layout events can target the app element.
            // Invalidate window name caches because successive banners reuse one host.
            resolver.invalidateAll()
            axLog.debug("handleAXEvent: layoutChanged — scheduling sweep")
            trackLayoutChange()
            return
        }

        if notification == kAXWindowCreatedNotification as String {
            let name = appName(for: element)
            if let name {
                logger.log("Window created — \(name)", tag: "AX")
            } else {
                let subrole = element.stringAttribute(kAXSubroleAttribute as String) ?? "none"
                logger.log("Window created — unknown (subrole: \(subrole))", tag: "AX")
            }
        }

        if notification == kAXWindowMovedNotification as String {
            if !customBannerManager.isActive(key: CFHash(element)),
               let movedAt = lastRepositionAt[CFHash(element)], Date().timeIntervalSince(movedAt) < 0.6 {
                axLog.debug("handleAXEvent: windowMoved within 0.6s of self-move — ignoring (animation churn)")
                return
            }
            let cur = element.point() ?? .zero
            let lastPos = lastSelfSetPositions[CFHash(element)] ?? .zero
            let drift = hypot(cur.x - lastPos.x, cur.y - lastPos.y)
            axLog.debug("handleAXEvent: windowMoved — cur=(\(cur.x, format: .fixed(precision: 1)),\(cur.y, format: .fixed(precision: 1))) lastSelf=(\(lastPos.x, format: .fixed(precision: 1)),\(lastPos.y, format: .fixed(precision: 1))) drift=\(drift, format: .fixed(precision: 1))")
            guard drift > 4 else {
                axLog.debug("handleAXEvent: drift ≤4, ignoring (self-induced move)")
                return
            }
        }

        if notification == kAXFocusedWindowChangedNotification as String ||
           notification == kAXMainWindowChangedNotification as String {
            let sz = element.size() ?? .zero
            axLog.debug("handleAXEvent: focus/mainWindow event — window size \(sz.width, format: .fixed(precision: 0))×\(sz.height, format: .fixed(precision: 0))")
            if sz.width > 700 || sz.height > 400 {
                axLog.debug("handleAXEvent: large window on focus event, skipping (likely NC panel)")
                return
            }
        }

        axLog.debug("handleAXEvent: proceeding to repositionWindow")
        repositionWindow(element)
    }

    private let destroySweepDebouncer = Debouncer()
    private var layoutTrackItems: [DispatchWorkItem] = []

    /// Follow native layout animations after their initial event, skipping followup sweeps if no
    /// banners exist.
    private func trackLayoutChange() {
        layoutTrackItems.forEach { $0.cancel() }
        layoutTrackItems.removeAll(keepingCapacity: true)
        // A pile already up starts following at once; the slide has begun.
        if !nativePiles.isEmpty { followPiles(for: Self.followDuration) }
        schedule(after: Self.layoutTrackDelays[0]) { [weak self] in
            guard let self, self.repositionVisibleWindows() else { return }
            self.followPiles(for: Self.followDuration)
            for delay in Self.layoutTrackDelays.dropFirst() {
                self.schedule(after: delay - Self.layoutTrackDelays[0]) { [weak self] in
                    self?.repositionVisibleWindows()
                }
            }
        }
    }
    private func schedule(after delay: Double, _ work: @escaping () -> Void) {
        let item = DispatchWorkItem(block: work)
        layoutTrackItems.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
    /// Sweep at the start and end; followPiles handles intermediate frames.
    private static let layoutTrackDelays: [Double] = [0.05, 0.8]
    private static let followDuration: Double = 0.8

    var nativePiles: [CFHashCode: NativePile] = [:]
    /// Whether the last follow frame still moved a pile.
    var followMoved = false
    var followTimer: DispatchSourceTimer?
    var followUntil: Double = 0

    private let settingsSettleDebouncer = Debouncer()
    private var burstWorkItems: [DispatchWorkItem] = []

    private func scheduleDestroySweep() {
        destroySweepDebouncer.schedule(delay: 0.12) { [weak self] in self?.repositionVisibleWindows() }
    }

    /// Place once per settings edit, with one debounced settle pass.
    /// Per frame bursts multiply synchronous AX traffic and stall dragging.
    private func applySettingsChange() {
        panelTakeover.settingsChanged(enabled: customNotificationCenterEnabled)
        if let settings, !settings.isActive {
            customBannerManager.dismissAll()
            overlayContent.removeAll()
            customPiles.removeAll()
        }
        placingFromSettings = true
        repositionVisibleWindows()
        placingFromSettings = false
        settingsSettleDebouncer.schedule(delay: 0.25) { [weak self] in
            self?.repositionVisibleWindows()
        }
    }

    /// Settings drags place immediately rather than gliding.
    var placingFromSettings = false

    private static let burstDelays: [Double] = [0.03, 0.06, 0.1, 0.2, 0.4, 0.8, 1.5, 2.5]

    /// Retry placement while macOS lays out asynchronously; each burst cancels the previous one.
    func burstReposition() {
        if let settings, !settings.isActive {
            customBannerManager.dismissAll()
            overlayContent.removeAll()
            customPiles.removeAll()
        }
        burstWorkItems.forEach { $0.cancel() }
        burstWorkItems.removeAll(keepingCapacity: true)
        repositionVisibleWindows()
        for delay in Self.burstDelays {
            let item = DispatchWorkItem { [weak self] in self?.repositionVisibleWindows() }
            burstWorkItems.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }

    /// Probe responsiveness before a sweep to avoid repeated main thread AX timeouts.
    private var ncProbe: (pid: pid_t, element: AXUIElement)?
    /// When Notification Center stopped answering, nil while it answers.
    private var ncUnresponsiveSince: Date?
    private var unresponsiveRetry: DispatchWorkItem?
    /// Back off failed probes from 0.25 to 2 seconds to bound main thread stalls.
    private var unresponsiveRetryDelay: Double = 0.25
    static let probeTimeout: Float = 0.15

    private func notificationCenterAnswers() -> Bool {
        guard ncPid > 0 else { return true }
        if ncProbe?.pid != ncPid {
            let element = AXUIElementCreateApplication(ncPid)
            // Shorten only the probe; action timeouts can cause successful actions to be retried.
            AXUIElementSetMessagingTimeout(element, Self.probeTimeout)
            ncProbe = (ncPid, element)
        }
        guard let probe = ncProbe?.element else { return true }
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(probe, kAXWindowsAttribute as CFString, &value) != .cannotComplete
    }

    /// Bound a sweep if Notification Center stops answering after the initial probe.
    static let sweepBudget: UInt64 = 400_000_000
    private var sweepStarted: UInt64?

    private var sweepOverran: Bool {
        guard let started = sweepStarted else { return false }
        return DispatchTime.now().uptimeNanoseconds - started > Self.sweepBudget
    }

    /// Skip unresponsive sweeps and retry later; log once per stall.
    private func sweepIfNotificationCenterAnswers() -> Bool {
        guard notificationCenterAnswers() else {
            waitForNotificationCenter()
            return false
        }
        if let since = ncUnresponsiveSince {
            ncUnresponsiveSince = nil
            unresponsiveRetryDelay = 0.25
            logger.log("Notification Center answering again after \(String(format: "%.1f", Date().timeIntervalSince(since)))s", tag: "AX")
        }
        return true
    }

    private func waitForNotificationCenter() {
        if ncUnresponsiveSince == nil {
            ncUnresponsiveSince = Date()
            logger.log("Notification Center isn't answering — waiting before placing banners", level: .warn, tag: "AX")
        }
        if unresponsiveRetry == nil {
            let item = DispatchWorkItem { [weak self] in
                self?.unresponsiveRetry = nil
                self?.repositionVisibleWindows()
            }
            unresponsiveRetry = item
            DispatchQueue.main.asyncAfter(deadline: .now() + unresponsiveRetryDelay, execute: item)
            unresponsiveRetryDelay = min(unresponsiveRetryDelay * 2, 2)
        }
    }

    /// Returns whether any window had something to place.
    @discardableResult
    func repositionVisibleWindows() -> Bool {
        guard sweepIfNotificationCenterAnswers() else { return false }
        let started = DispatchTime.now().uptimeNanoseconds
        sweepStarted = started
        defer {
            if sweepOverran { waitForNotificationCenter() }
            sweepStarted = nil
            let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
            nnTiming("sweep", ms)
            if ms > 1000 {
                logger.log("Notification Center slow to answer — a sweep took \(String(format: "%.1f", ms / 1000))s", level: .warn, tag: "AX")
            }
        }
        guard let ncApp else {
            log.debug("repositionVisibleWindows: ncApp is nil, skipping")
            return false
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ncApp, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else {
            log.debug("repositionVisibleWindows: failed to get windows from ncApp")
            return false
        }
        log.debug("repositionVisibleWindows: \(windows.count) window(s) from ncApp")
        sweepBanners = [:]
        defer { sweepBanners = nil }
        playSounds(in: windows)
        if !dismissTimers.armedIDs.isEmpty || !closedBannerIDs.isEmpty || !expiredBannerIDs.isEmpty
            || !unreadableBannerSweeps.isEmpty
            || !bannerFirstSeen.isEmpty || !stackPresses.isEmpty {
            let refs = windows.flatMap { banners(in: $0) }
            let present = Set(refs.compactMap(\.id))
            dismissTimers.prune(keeping: present)
            closedBannerIDs.formIntersection(present)
            expiredBannerIDs.formIntersection(present)
            // Keep hidden stack members' first seen times so expansion cannot reorder the pile.
            if !refs.contains(where: \.isCollapsedStack) {
                bannerFirstSeen = bannerFirstSeen.filter { present.contains($0.key) }
                bannerAppNames = bannerAppNames.filter { present.contains($0.key) }
                bannerWidthsRead.formIntersection(present)
                bannerContentHeights = bannerContentHeights.filter { present.contains($0.key) }
            }
            stackPresses = stackPresses.filter { present.contains($0.key) }
            unreadableBannerSweeps = unreadableBannerSweeps.filter { present.contains($0.key) }
        }
        let baseTargets: [(AXUIElement, RepositionTarget)] = windows.compactMap { w in
            guard !sweepOverran, let t = targetOrigin(for: w, stackIndex: 0) else { return nil }
            return (w, t)
        }
        log.debug("repositionVisibleWindows: \(baseTargets.count) repositionable target(s)")
        for (i, (window, base)) in baseTargets.enumerated() {
            guard !sweepOverran else { break }
            if allExpired(window) {
                hideOffscreen(window, atX: base.windowOrigin.x)
                continue
            }
            let idx = baseTargets[..<i].filter { sameAnchor($0.1, base) }.count
            log.debug("repositionVisibleWindows: window[\(i)] stackIndex=\(idx) anchor=\(base.placement.position.rawValue, privacy: .public)")
            // Reuse `base` only for the first window at its anchor; other targets need their stack
            // offset applied.
            snapWindow(window, stackIndex: idx, precomputed: idx == 0 ? base : nil)
        }
        return !baseTargets.isEmpty
    }

    /// Sound new banners only; ignore panel history and arrivals while paused or disabled.
    private func playSounds(in windows: [AXUIElement]) {
        guard let settings, settings.isActive, settings.playsAnySound else {
            sounds.reset()
            return
        }
        let up = windows.filter { !isNCPanelOpen($0) }.flatMap { window in
            banners(in: window).compactMap { ref in
                ref.id.map { id in
                    (id: id, appName: { AppNameResolver.appName(of: ref.element) })
                }
            }
        }
        sounds.sweep(up, soundFor: settings.notificationSound(for:))
    }

    struct BannerRef {
        let element: AXUIElement
        let id: String?
        /// Several Persistent banners folded into one; see `openCollapsedStacks`.
        let isCollapsedStack: Bool
    }

    /// Share one AX banner traversal per window within a sweep to avoid repeated IPC.
    private var sweepBanners: [CFHashCode: [BannerRef]]?

    func banners(in window: AXUIElement) -> [BannerRef] {
        let key = CFHash(window)
        if let cached = sweepBanners?[key] { return cached }
        let found = resolver.findBannerElements(in: window).map {
            BannerRef(element: $0, id: $0.identifier,
                      isCollapsedStack: $0.stringAttribute(kAXSubroleAttribute as String) == Self.collapsedStackSubrole)
        }
        if sweepBanners != nil { sweepBanners?[key] = found }
        return found
    }

    /// Cache screen sharing checks for half a second; each check walks the full system window list.
    private var capturingCache: (checkedAt: Date, value: Bool)?

    private func isCapturingThrottled() -> Bool {
        if let c = capturingCache, Date().timeIntervalSince(c.checkedAt) < 0.5 { return c.value }
        let value = Self.isCapturing()
        capturingCache = (Date(), value)
        return value
    }

    private static func isCapturing() -> Bool {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.screensharing.agent").isEmpty {
            return true
        }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { ($0[kCGWindowOwnerName as String] as? String) == "screensharing" }
    }

    var generation: [CFHashCode: Int] = [:]
    var lastSelfSetPositions: [CFHashCode: CGPoint] = [:]
    var lastRepositionAt: [CFHashCode: Date] = [:]
    var overlayContent: [CFHashCode: BannerContent] = [:]
    /// Permanently parked hosts for legacy banners without identifiers; see closeBanner.
    var dismissedKeys: Set<CFHashCode> = []
    let dismissTimers = BannerDismissTimers()
    /// Custom overlays per NC window, top to bottom; see `syncCustomPile`.
    var customPiles: [CFHashCode: [PileSlot]] = [:]
    /// Do not recreate overlays for closed banners while macOS finishes removing their AX elements.
    var closedBannerIDs: Set<String> = []
    /// Expired banners stay in Notification Center but have no visible overlay.
    var expiredBannerIDs: Set<String> = []
    /// When each banner was first seen (system uptime), for ordering a custom pile.
    var bannerFirstSeen: [String: Double] = [:]
    /// Failed content reads before falling back to a plain overlay.
    var unreadableBannerSweeps: [String: Int] = [:]
    var loggedSkippedKeys: Set<CFHashCode> = []
    /// targetOrigin runs many times per sweep; log the host's stack only when it changes.
    var lastLoggedHostBannerCount = 1
    var testGroupID: UUID?? = nil
    var testBannerWindow: AXUIElement? = nil
    var pendingTestTitle: String? = nil

    let customBannerManager = CustomBannerManager()

    var isDisplaySleeping = false
    var pendingWakeWindows: [AXUIElement] = []
    var lastWakeAt: Date?
    var lastScreenChangeAt: Date?

    let screenParamsDebouncer = Debouncer()

    var wakeRestartItem: DispatchWorkItem?
    var axEventsSinceWake = 0

    var scaleTimer: DispatchSourceTimer?
    var activeBannerElement: AXUIElement? = nil
    var targetBannerSize: CGSize = .zero

    let iconCache = AppIconCache.shared

    /// Use the last settled native width; entrance and exit animations report transient widths.
    var settledBannerWidth = NotificationRepositioner.bannerSize.width
    /// The height each banner's overlay content needs, for the content and width it was measured at.
    var bannerContentHeights: [String: (content: BannerContent, width: CGFloat, height: CGFloat)] = [:]
    /// Read each banner width once after settling and before it can leave.
    var bannerWidthsRead: Set<String> = []

    /// Cache app names by banner after reading its labelled title to avoid repeated AX traversals.
    var bannerAppNames: [String: String] = [:]

    /// Times each collapsed stack was pressed, by its identifier.
    var stackPresses: [String: Int] = [:]

    /// Mirrors the native banner menu through NCMenus and keeps the banner visible while in use.
    func bannerMenu(id: String) -> BannerMenuSource {
        BannerMenuSource(
            items: { [weak self] withAppActions, done in
                guard let self, let el = self.bannerElement(id: id), let window = Self.window(of: el) else { return }
                self.interactingBanners.insert(id)
                self.customBannerManager.holdOpen(key: self.overlayKey(id))
                let appActions = NotificationActions.appActions(of: el)
                NCMenus.read(of: NCMenus.target(of: el), in: window, logger: self.logger) { items in
                    guard var items else { return }
                    if !withAppActions {
                        while let first = items.first, first.kind == .action, appActions.contains(first.title) { items.removeFirst() }
                        if items.first?.kind == .separator { items.removeFirst() }
                    }
                    if !items.isEmpty { done(items) }
                }
            },
            choose: { [weak self] item in
                guard let self, let el = self.bannerElement(id: id) else { return }
                // Route app actions through their reply handling.
                if item.kind == .action, NotificationActions.appActions(of: el).contains(item.title) {
                    self.performBannerAction(item.title, id: id)
                    return
                }
                guard let window = Self.window(of: el) else { return }
                self.logger.log("Banner menu item \(item.title)", tag: "Custom")
                NCMenus.read(of: NCMenus.target(of: el), in: window, press: item, logger: self.logger) { [weak self] _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.refreshBannerContent(id: id) }
                }
            })
    }

    private static func window(of el: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXWindowAttribute as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    // MARK: Custom banner actions

    let bannerActions = NotificationActions()
    /// Interacting overlays refresh each sweep and suspend automatic dismissal.
    var interactingBanners: Set<String> = []
    /// Banners expanded only to stop them expiring, and released ones still to collapse; see
    /// holdBanner.
    var heldBanners: Set<String> = []
    private var releasedBanners: Set<String> = []
    /// Mirrors an open reply; typing goes to the real banner's field.
    private var bannerReplyTimer: Timer?

    private func bannerElement(id: String) -> AXUIElement? {
        guard let ncApp else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ncApp, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        for window in windows {
            if let found = resolver.findBannerElements(in: window).first(where: { $0.identifier == id }) { return found }
        }
        return nil
    }

    func toggleBannerDetails(id: String) {
        guard let el = bannerElement(id: id) else { return }
        interactingBanners.insert(id)
        customBannerManager.holdOpen(key: overlayKey(id))
        // Expanding or collapsing it themselves: no late collapse of ours should undo that.
        releasedBanners.remove(id)
        if heldBanners.remove(id) != nil {
            // Expanded, or still expanding, to hold it: show the details it has. Asking again
            // while it expands leaves Notification Center ignoring Hide Details. Once expanded the
            // real one doesn't change size, so nothing else starts the sweep that resizes ours.
            refreshBannerContent(id: id)
            repositionVisibleWindows()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.refreshBannerContent(id: id)
                self?.repositionVisibleWindows()
            }
            return
        }
        let collapsing = NotificationActions.isExpanded(el)
        bannerActions.toggleDetails(of: el)
        if collapsing { confirmCollapsed(id: id, tries: 3) }
        // The real banner grows or shrinks, and the sweep that follows resizes ours.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refreshBannerContent(id: id) }
    }

    /// macOS expires a banner after a few seconds unless the pointer is on it, and ours hides
    /// it off screen, so it would expire under the pointer, even while its menu is open. An expanded
    /// banner doesn't expire: expand the real one while the pointer is on ours, and collapse it
    /// once the pointer and any menu have left, which restarts macOS's countdown as on a real one.
    func holdBanner(id: String, _ hovering: Bool) {
        guard hovering else {
            releaseBannerIfLeft(id: id)
            return
        }
        // Hover also flickers on as ours resizes under a pointer that has already left.
        guard isPointerOnBanner(id: id), !heldBanners.contains(id), let el = bannerElement(id: id),
              !NotificationActions.isExpanded(el) else { return }
        // Hold first so the sweep that sees it expand keeps ours collapsed.
        heldBanners.insert(id)
        guard el.performCustomAction(namedAnyOf: NCActionNames.showDetails) else {
            heldBanners.remove(id)
            return
        }
        watchHeldBanner(id: id)
    }

    /// Hover reports can miss the pointer leaving, as when ours shrinks under it, and a banner
    /// held by mistake would never expire and keep the next ones from showing; so check where
    /// the pointer is instead.
    private func watchHeldBanner(id: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.heldBanners.contains(id) else { return }
            if !self.releaseBannerIfLeft(id: id) { self.watchHeldBanner(id: id) }
        }
    }

    /// Collapses a held banner once neither the pointer nor a menu of ours is on it; true when
    /// it's no longer held.
    @discardableResult
    private func releaseBannerIfLeft(id: String) -> Bool {
        guard heldBanners.contains(id) else { return true }
        guard !MenuAnchor.isOpen, !isPointerOnBanner(id: id) else { return false }
        heldBanners.remove(id)
        collapseReleased(id: id, tries: 4)
        return true
    }

    /// The real banner can still be expanding when it's released, before it offers Hide Details;
    /// look again shortly so it doesn't stay expanded and stop expiring.
    private func collapseReleased(id: String, tries: Int) {
        releasedBanners.insert(id)
        guard let el = bannerElement(id: id) else {
            releasedBanners.remove(id)
            return
        }
        if NotificationActions.isExpanded(el) {
            releasedBanners.remove(id)
            el.performCustomAction(namedAnyOf: NCActionNames.hideDetails)
            return
        }
        guard tries > 0 else {
            releasedBanners.remove(id)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.releasedBanners.contains(id), !self.heldBanners.contains(id) else { return }
            self.collapseReleased(id: id, tries: tries - 1)
        }
    }

    /// Notification Center sometimes ignores Hide Details on a banner it has just expanded; ask
    /// again until it shrinks, then hold it again if it shrank under the pointer.
    private func confirmCollapsed(id: String, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, !self.heldBanners.contains(id), let el = self.bannerElement(id: id) else { return }
            guard NotificationActions.isExpanded(el) else {
                if self.isPointerOnBanner(id: id) { self.holdBanner(id: id, true) }
                return
            }
            guard tries > 0 else { return }
            el.performCustomAction(namedAnyOf: NCActionNames.hideDetails)
            self.confirmCollapsed(id: id, tries: tries - 1)
        }
    }

    private func isPointerOnBanner(id: String) -> Bool {
        customBannerManager.frame(key: overlayKey(id))?.contains(NSEvent.mouseLocation) == true
    }

    func performBannerAction(_ name: String, id: String) {
        guard let el = bannerElement(id: id) else {
            logger.log("Banner action \(name): its notification is gone", level: .warn, tag: "Custom")
            return
        }
        interactingBanners.insert(id)
        customBannerManager.holdOpen(key: overlayKey(id))
        logger.log("Banner action \(name)", tag: "Custom")
        let performed = bannerActions.perform(name, id: id, on: el) { [weak self] opensReply in
            self?.refreshBannerContent(id: id)
            if opensReply { self?.mirrorBannerReplies() }
        }
        if !performed {
            logger.log("Banner action \(name) not offered by the notification; it offers \(NotificationActions.appActions(of: el))",
                       level: .warn, tag: "Custom")
        }
    }

    private func refreshBannerContent(id: String) {
        guard let el = bannerElement(id: id),
              let content = extractBannerContent(from: el, knownAppName: nil) else { return }
        customBannerManager.update(key: overlayKey(id), content: content)
    }

    private func mirrorBannerReplies() {
        guard bannerReplyTimer == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                var replying = false
                for id in self.interactingBanners {
                    guard let el = self.bannerElement(id: id) else { continue }
                    if NotificationActions.replyField(in: el) != nil { replying = true }
                    self.refreshBannerContent(id: id)
                }
                if !replying {
                    self.bannerReplyTimer?.invalidate()
                    self.bannerReplyTimer = nil
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        bannerReplyTimer = timer
    }
}
