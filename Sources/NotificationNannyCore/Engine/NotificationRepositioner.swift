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
    /// Notification Center shows banners that Accessibility can't reach; see
    /// NotificationRepositioner+StaleAccessibility.
    @Published package internal(set) var bannersUnreadable = false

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
            registerStaleAccessibilityLab()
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
                guard let self else { return }
                for bound in self.testWindows.values { self.snapWindow(bound.window, stackOffset: 0) }
            }
            .store(in: &cancellables)
        // This runs while SwiftUI builds the app's scenes. Laying out banners or a Clear All pill
        // inside that update aborts the app, so banners already up wait a turn.
        startObserving(deferringFirstSweep: true)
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

    func startObserving(deferringFirstSweep: Bool = false) {
        guard hasAccessibilityPermission else {
            permissionMonitor.startPollingIfNeeded { [weak self] in
                self?.hasAccessibilityPermission = true
                self?.startObserving()
            }
            return
        }
        // Restarting on the same Notification Center, as after a wake, its banners are the same:
        // they keep their deadlines and their order in the pile.
        let sameProcess = isObserving && ncPid > 0 && axController.currentProcessPid == ncPid
        teardownObserver(keepingBannerState: sameProcess)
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
        if deferringFirstSweep {
            DispatchQueue.main.async { [weak self] in self?.repositionVisibleWindows() }
        } else {
            repositionVisibleWindows()
        }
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
            noteActiveState()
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

    private func teardownObserver(keepingBannerState: Bool = false) {
        panelTakeover.stopClockShield()
        axController.stop()
        isObserving = false
        lastSelfSetPositions.removeAll()
        lastRepositionAt.removeAll()
        generation.removeAll()
        overlayContent.removeAll()
        dismissedKeys.removeAll()
        if !keepingBannerState {
            dismissTimers.cancelAll()
            bannerFirstSeen.removeAll()
        }
        customPiles.removeAll()
        bannerAppNames.removeAll()
        bannerTexts.removeAll()
        hiddenBannerIDs.removeAll()
        bannerWidthsRead.removeAll()
        bannerContentHeights.removeAll()
        stackPresses.removeAll()
        nativePiles.removeAll()
        followTimer?.cancel()
        followTimer = nil
        // Closed and expired banners stay remembered: after a wake macOS can list them again.
        unreadableBannerSweeps.removeAll()
        loggedSkippedKeys.removeAll()
        resolver.invalidateAll()
        iconCache.invalidateAll()
        customBannerManager.dismissAll()
        pileClearButtons.removeAll()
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
            testWindows.removeValue(forKey: key)
            dropFallbackHostIfDestroyed(element)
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
            if fakeStaleAccessibility != nil { fakeUnreadableArrival() }
            rememberHost(from: element)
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
        repositionWindow(element, created: notification == kAXWindowCreatedNotification as String)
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
        noteActiveState()
        applyAutoDismissChange()
        placingFromSettings = true
        lastSettingsPlacement = ProcessInfo.processInfo.systemUptime
        repositionVisibleWindows()
        placingFromSettings = false
        settingsSettleDebouncer.schedule(delay: 0.25) { [weak self] in
            self?.repositionVisibleWindows()
        }
    }

    private var appliedAutoDismiss: Double?

    /// A new auto dismiss time applies to banners already up: off cancels their timers, another
    /// time starts it afresh. Sweeps alone keep each banner's deadline.
    private func applyAutoDismissChange() {
        let seconds = settings?.autoDismissSeconds ?? 0
        defer { appliedAutoDismiss = seconds }
        guard let before = appliedAutoDismiss, before != seconds else { return }
        dismissTimers.cancelAll()
        customBannerManager.resetDismissTimers(autoDismissSeconds: seconds)
        logger.log("Auto dismiss changed to \(Int(seconds))s — applied to banners already up", tag: "Banner")
    }

    /// Whether banners were being placed at the last check; see noteActiveState.
    private var wasPlacing = true

    /// Hands banners back once when placing stops (snooze, disable, a screen sharing pause).
    func noteActiveState() {
        let placing = settings?.isActive != false && !isPausedByEnvironment()
        defer { wasPlacing = placing }
        guard wasPlacing, !placing else { return }
        handBannersBack(reason: settings?.isActive == false ? "Paused or disabled" : "Screen sharing started")
    }

    /// Settings drags place immediately rather than gliding.
    var placingFromSettings = false
    /// When a settings edit last placed banners. Other sweeps during a drag place directly too,
    /// or their glides lag behind the pointer.
    var lastSettingsPlacement: Double = -.infinity

    /// Whether a sweep now glides custom banners to their new spots.
    var glidesCustomBanners: Bool {
        !placingFromSettings && !Self.followsSettingsEdit(now: ProcessInfo.processInfo.systemUptime,
                                                           lastEdit: lastSettingsPlacement)
    }

    /// Whether a sweep at `now` belongs to a settings edit still in progress.
    nonisolated static func followsSettingsEdit(now: Double, lastEdit: Double) -> Bool {
        now - lastEdit < settingsEditWindow
    }

    /// Longer than the settle pass, so it places directly too.
    nonisolated static let settingsEditWindow: Double = 0.4

    private static let burstDelays: [Double] = [0.03, 0.06, 0.1, 0.2, 0.4, 0.8, 1.5, 2.5]

    /// Retry placement while macOS lays out asynchronously; each burst cancels the previous one.
    func burstReposition() {
        noteActiveState()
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
        guard ncApp != nil else {
            log.debug("repositionVisibleWindows: ncApp is nil, skipping")
            return false
        }
        guard let windows = ncWindows() else {
            log.debug("repositionVisibleWindows: failed to get windows from ncApp")
            return false
        }
        log.debug("repositionVisibleWindows: \(windows.count) window(s) from ncApp")
        sweepBanners = [:]
        defer { sweepBanners = nil }
        playSounds(in: windows)
        let held = isDisplaySleeping ? windows.filter { !banners(in: $0).isEmpty && holdsForSleep($0) } : []
        if !held.isEmpty { return false }
        if !dismissTimers.armedIDs.isEmpty || !closedBannerIDs.isEmpty || !expiredBannerIDs.isEmpty
            || !unreadableBannerSweeps.isEmpty
            || !bannerFirstSeen.isEmpty || !stackPresses.isEmpty || !placeholderBanners.isEmpty
            || !interactingBanners.isEmpty || !bannerTexts.isEmpty || !hiddenBannerIDs.isEmpty {
            let refs = windows.flatMap { banners(in: $0) }
            let present = Set(refs.compactMap(\.id))
            let collapsed = refs.contains(where: \.isCollapsedStack)
            if Self.listsEveryBanner(count: refs.count, hasCollapsedStack: collapsed) {
                dismissTimers.prune(keeping: present)
                closedBannerIDs.formIntersection(present)
                expiredBannerIDs.formIntersection(present)
            }
            // Across every host at once: pruning per host dropped a reply going on in another.
            for id in interactingBanners where !present.contains(id) { bannerActions.forget(id) }
            interactingBanners.formIntersection(present)
            actingBanners.formIntersection(present)
            replyingBanners.formIntersection(present)
            // Keep hidden stack members' first seen times so expansion cannot reorder the pile.
            if !collapsed {
                bannerFirstSeen = bannerFirstSeen.filter { present.contains($0.key) }
                bannerAppNames = bannerAppNames.filter { present.contains($0.key) }
                bannerTexts = bannerTexts.filter { present.contains($0.key) }
                hiddenBannerIDs.formIntersection(present)
                bannerWidthsRead.formIntersection(present)
                bannerContentHeights = bannerContentHeights.filter { present.contains($0.key) }
            }
            stackPresses = stackPresses.filter { present.contains($0.key) }
            placeholderBanners.formIntersection(present)
            unreadableBannerSweeps = unreadableBannerSweeps.filter { present.contains($0.key) }
        }
        let baseTargets: [(AXUIElement, RepositionTarget)] = windows.compactMap { w in
            guard !sweepOverran, let t = targetOrigin(for: w, stackOffset: 0) else { return nil }
            return (w, t)
        }
        log.debug("repositionVisibleWindows: \(baseTargets.count) repositionable target(s)")
        noteSweepTargets(baseTargets)
        var placedHeights: [CGFloat] = []
        var placedTargets: [RepositionTarget] = []
        for (i, (window, base)) in baseTargets.enumerated() {
            guard !sweepOverran else { break }
            if allExpired(window) {
                hideOffscreen(window, atX: base.windowOrigin.x)
                continue
            }
            let above = zip(placedTargets, placedHeights).filter { sameAnchor($0.0, base) }.map(\.1)
            let offset = Self.stackOffset(above: above)
            placedTargets.append(base)
            placedHeights.append(base.bannerSize.height)
            log.debug("repositionVisibleWindows: window[\(i)] stackOffset=\(offset) anchor=\(base.placement.position.rawValue, privacy: .public)")
            // Reuse `base` only for the first window at its anchor; other targets need their stack
            // offset applied.
            snapWindow(window, stackOffset: offset, precomputed: above.isEmpty ? base : nil)
        }
        return !baseTargets.isEmpty
    }

    /// Sound new banners only; ignore panel history and arrivals while paused or disabled.
    private func playSounds(in windows: [AXUIElement]) {
        // A screen sharing pause counts as paused: banners are macOS's then, and so is the sound.
        // Resetting takes the banners up when it ends as the baseline, so none plays late.
        guard let settings, settings.isActive, settings.playsAnySound, !isPausedByEnvironment() else {
            sounds.reset()
            return
        }
        let refs = windows.filter { !isNCPanelOpen($0) }.flatMap { banners(in: $0) }
        let elements = Dictionary(refs.compactMap { ref in ref.id.map { ($0, ref.element) } },
                                  uniquingKeysWith: { a, _ in a })
        let up = refs.compactMap { ref in
            ref.id.map { id in (id: id, appName: { AppNameResolver.appName(of: ref.element) }) }
        }
        sounds.sweep(up) { app, id in
            settings.notificationSound(forApp: app, text: {
                elements[id].flatMap { self.notificationText(of: $0, id: id, appName: app) }
            })
        }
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
    /// Overlays drawn with the app name alone; their text is read again until it is there.
    var placeholderBanners: Set<String> = []
    var unreadableRetry: DispatchWorkItem?
    var loggedSkippedKeys: Set<CFHashCode> = []
    /// targetOrigin runs many times per sweep; log the host's stack only when it changes.
    var lastLoggedHostBannerCount = 1
    var activeTests = ActiveTests()
    /// Windows bound to a test by its title: on older macOS each banner has a window of its own.
    var testWindows: [CFHashCode: (window: AXUIElement, title: String)] = [:]
    var testExpiries: [String: DispatchWorkItem] = [:]
    var testExpiry: DispatchWorkItem?
    /// The self check in progress; see NotificationRepositioner+SelfCheck.
    var selfCheckRun: SelfCheckRun?
    package private(set) lazy var selfCheck: SelfCheckController = makeSelfCheckController()

    let customBannerManager = CustomBannerManager()
    let pileClearButtons = PileClearButtons()

    var ncHealth = NCAccessibilityHealth()
    /// Notification Center's banner window found by hit testing while AXWindows omits it.
    var fallbackHost: AXUIElement?
    /// The banner window as AXWindows last listed it. Parked off screen it stays on the desktop it
    /// was parked on, and AXWindows lists only the current desktop's windows.
    var rememberedHost: AXUIElement?
    var readsRememberedHost = false
    var fakeStaleAccessibility: StaleAccessibilityFake?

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
    /// Banner text for keyword groups, read until it settles; see notificationText(of:id:appName:).
    var bannerTexts: [String: (text: NotificationText, settled: Bool)] = [:]
    /// Banners whose chosen action hasn't reported back yet, and those with a reply open.
    var actingBanners: Set<String> = []
    var replyingBanners: Set<String> = []
    /// Banners a hiding group keeps off screen, logged once each.
    var hiddenBannerIDs: Set<String> = []

    /// Times each collapsed stack was pressed, by its identifier.
    var stackPresses: [String: Int] = [:]

    let bannerActions = NotificationActions()
    /// Interacting overlays refresh each sweep and suspend automatic dismissal.
    var interactingBanners: Set<String> = []
    /// Banners expanded only to stop them expiring, and released ones still to collapse; see
    /// holdBanner.
    var heldBanners: Set<String> = []
    var releasedBanners: Set<String> = []
    /// Mirrors an open reply; typing goes to the real banner's field.
    var bannerReplyTimer: Timer?
}
