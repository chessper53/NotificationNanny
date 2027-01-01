import AppKit
@preconcurrency import ApplicationServices

extension NotificationRepositioner {
    func registerSleepWakeObservers() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor [weak self] in self?.handleDisplaySleep() } }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor [weak self] in self?.handleDisplayWake() } }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor [weak self] in self?.handleSystemWake() } }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor [weak self] in self?.handleScreenParametersChange() } }

        // Switching desktops changes what AXWindows lists without any Accessibility event.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor [weak self] in self?.repositionVisibleWindows() } }
    }

    private func handleScreenParametersChange() {
        lastScreenChangeAt = Date()
        logger.log("Screen configuration changed — re-evaluating banner positions", tag: "System")
        logScreenTopology(reason: "screen change")
        screenParamsDebouncer.schedule(delay: 0.4) { [weak self] in self?.burstReposition() }
    }

    private func logScreenTopology(reason: String) {
        let screens = NSScreen.screens
        let forced = settings?.targetDisplayID ?? 0
        logger.log("Displays after \(reason): \(screens.count) — forced target id=\(forced)", tag: "Display")
        for screen in screens {
            logger.log("  · \(screen.nannyLogDescriptor)", tag: "Display")
        }
    }

    func recentDisplayEventDescription() -> String? {
        RecentDisplayEvent.describe(now: Date(),
                                    events: [("wake", lastWakeAt), ("screen change", lastScreenChangeAt)])
    }

    /// While the display sleeps with hold on, a banner is parked and queued for wake instead of
    /// being drawn or timed: every path that places banners asks here first, so a short timeout
    /// can't run out in the dark. Returns whether the window was held.
    @discardableResult
    func holdsForSleep(_ window: AXUIElement) -> Bool {
        guard let settings, settings.holdWhileAsleep, settings.isActive, isDisplaySleeping,
              !isPausedByEnvironment(), !isProtectedWidget(window) else { return false }
        setWindowPosition(window, to: Self.parkPoint)
        if !pendingWakeWindows.contains(where: { CFEqual($0, window) }) {
            pendingWakeWindows.append(window)
        }
        return true
    }

    private func handleDisplaySleep() {
        guard let settings, settings.holdWhileAsleep else { return }
        // Paused, banners are macOS's: parking them now would hide them for the rest of the pause.
        guard settings.isActive, !isPausedByEnvironment() else { return }
        isDisplaySleeping = true
        logger.log("Display sleeping — holding banners", tag: "System")
        guard let windows = ncWindows() else { return }
        var parkedBanners = 0
        var skippedWidgets = 0
        for window in windows {
            if isProtectedWidget(window) { skippedWidgets += 1; continue }
            setWindowPosition(window, to: Self.parkPoint)
            parkedBanners += 1
            if !pendingWakeWindows.contains(where: { CFEqual($0, window) }) {
                pendingWakeWindows.append(window)
            }
        }
        logger.log("Display sleep — parked \(parkedBanners) banner(s), left \(skippedWidgets) desktop widget(s) in place", tag: "Widget")
    }

    /// After system wake, reattach if the PID changed and sweep arrivals missed during sleep.
    func handleSystemWake() {
        lastWakeAt = Date()
        logger.log("System woke — checking NC attachment", tag: "System")
        checkObserverAttachment(reason: "system wake")
        burstReposition()
        scheduleWakeRestart()
    }

    /// Restart once after wake to recover suspected lost AX delivery; logs distinguish silence from
    /// new arrivals.
    private func scheduleWakeRestart() {
        wakeRestartItem?.cancel()
        axEventsSinceWake = 0
        let atWake = bannersUpCount()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isObserving else { return }
            let now = self.bannersUpCount()
            let deaf = now > atWake && self.axEventsSinceWake == 0
            self.logger.log("Wake restart — banners \(atWake) at wake, \(now) now, \(self.axEventsSinceWake) AX event(s) in between\(deaf ? "; observer looked deaf" : "")",
                            level: deaf ? .warn : .info, tag: "AX")
            self.startObserving()
        }
        wakeRestartItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wakeRestartDelay, execute: item)
    }
    private static let wakeRestartDelay: Double = 2

    private func bannersUpCount() -> Int {
        guard let windows = ncWindows() else { return 0 }
        return windows.reduce(0) { $0 + resolver.findBannerElements(in: $1).count }
    }

    private func handleDisplayWake() {
        lastWakeAt = Date()
        isDisplaySleeping = false
        checkObserverAttachment(reason: "display wake")
        guard !pendingWakeWindows.isEmpty else { return }
        let queued = pendingWakeWindows
        pendingWakeWindows = []
        logger.log("Display woke — repositioning \(queued.count) held banner(s)", tag: "System")
        logScreenTopology(reason: "wake")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            for window in queued { self.repositionWindow(window) }
            if let secs = self.settings?.autoDismissSeconds {
                self.customBannerManager.resetDismissTimers(autoDismissSeconds: secs)
            }
        }
    }
}
