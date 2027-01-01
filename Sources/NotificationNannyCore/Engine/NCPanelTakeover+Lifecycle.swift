import AppKit
@preconcurrency import ApplicationServices

extension NCPanelTakeover {
    func begin() {
        // During a rapid reopen AXWindows can omit the closing host that is still parked. It is
        // already ours; reuse that exact element rather than mistaking a desktop widget for it.
        guard let host = hostWindow() ?? goingHome?.window, let origin = host.point() else {
            if Self.timing { FileHandle.standardError.write(Data("[clock check] opening host unavailable\n".utf8)) }
            return
        }
        window = host
        // A reopened panel still has its previous restore destination.
        if let going = goingHome, CFEqual(going.window, host) {
            going.work.cancel()
            home = going.home
        } else {
            home = origin
        }
        goingHome?.work.cancel()
        goingHome = nil
        isActive = true
        openedAt = ProcessInfo.processInfo.systemUptime
        Self.openedAtForMarks = openedAt
        // Park before other work to prevent a visible native frame.
        desiredOrigin = CGPoint(x: origin.x, y: Self.parkedY)
        keepInPlace(waiting: true)
        options = readOptions()
        let screen = preferredScreen() ?? clockScreen ?? Self.screen(atAXPoint: origin) ?? NSScreen.main ?? NSScreen.screens[0]
        clockScreen = nil
        onBegin?()
        stopWidgets()
        // The remembered widgets show at once; the opening read then needn't look for them.
        if !earlyShown { widgets = cachedWidgets() }
        refresh(now: true)
        // Keep the panel open while its position is dragged in Settings.
        router.otherWindows = { [weak self] in
            NSApp.windows.filter { $0.isVisible && $0.level == .normal && $0 !== self?.panel.window }
        }
        // Closing sends no event, and the watchdog would leave ours up for up to a quarter second.
        router.pressedElsewhere = { [weak self] in
            for delay in [0.06, 0.14] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    guard let self, self.isActive else { return }
                    self.evaluate(trigger: "press elsewhere")
                }
            }
        }
        guard router.start(for: panel.window) else {
            // Without the router the first click on our panel would close the real one.
            logger.log("Custom Notification Center needs an event tap, which macOS refused — showing the real one",
                       level: .warn, tag: "Panel")
            end(reason: "no event tap", stillOpen: true)
            return
        }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate(trigger: "watchdog") }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
        showWhenFilled(on: screen, deadline: ProcessInfo.processInfo.systemUptime + 0.3)
        if Self.timing { watchForStalls() }
    }

    private func watchForStalls() {
        stallTimer?.invalidate()
        var last = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 0.01, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                let now = ProcessInfo.processInfo.systemUptime
                guard let self, now - self.openedAt < 2 else { return timer.invalidate() }
                if now - last > 0.05 {
                    Self.mark("STALL \(Int((now - last) * 1000)) ms ending")
                }
                last = now
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        stallTimer = timer
    }

    /// NN_TIMING=1: a step of opening, in ms since Notification Center opened.
    static func mark(_ what: String) {
        guard timing else { return }
        FileHandle.standardError.write(Data("[open] \(what) at \(Int((ProcessInfo.processInfo.systemUptime - openedAtForMarks) * 1000)) ms\n".utf8))
    }
    private static var openedAtForMarks: Double = 0

    /// Wait for the AX list before showing ours to avoid flashing an empty panel.
    private func showWhenFilled(on screen: NSScreen, deadline: Double) {
        guard isActive else { return }
        if snapshot.isEmpty, !earlyShown, ProcessInfo.processInfo.systemUptime < deadline {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                self?.refresh()
                self?.showWhenFilled(on: screen, deadline: deadline)
            }
            return
        }
        if earlyShown {
            // Already on screen from the clock click; showing again would restart its animation.
            earlyShown = false
            earlyTimeout?.cancel()
            earlyTimeout = nil
        } else {
            panel.show(on: screen)
        }
        if Self.timing {
            FileHandle.standardError.write(Data("[timing] panel shown \(Int((ProcessInfo.processInfo.systemUptime - openedAt) * 1000)) ms after Notification Center opened, \(snapshot.rowCount) rows\n".utf8))
        }
        logger.log("Notification Center opened — showing NotificationNanny's list (\(snapshot.rowCount) notification(s))",
                   tag: "Panel")
        startWidgets()
    }

    func end(reason: String, stillOpen: Bool = false) {
        router.stop()
        panel.hide(after: options.animation.outroDuration)
        stopWidgets()
        replyTimer?.invalidate()
        replyTimer = nil
        actions.forgetAll()
        watchdog?.invalidate()
        watchdog = nil
        pendingRefresh?.cancel()
        refreshBurst.forEach { $0.cancel() }
        refreshBurst = []
        dropSeenAt = nil
        checkAgain = nil
        menu = nil
        if let window, let home {
            if stillOpen {
                parkingGuard?.cancel()
                parkingGuard = nil
                Self.restore(window, home)
                onEnd?()
            } else {
                let work = DispatchWorkItem { [weak self] in
                    guard let self, let going = self.goingHome else { return }
                    self.goingHome = nil
                    self.updateParkingGuard()
                    Self.restore(going.window, going.home)
                    self.onEnd?()
                }
                goingHome = (window, home, work)
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeAnimation, execute: work)
            }
        } else {
            onEnd?()
        }
        isActive = false
        window = nil
        home = nil
        desiredOrigin = nil
        rowElements = [:]
        groupButtons = [:]
        sectionButtons = [:]
        editWidgetsButton = nil
        clearMenuButton = nil
        lastShown = snapshot
        // Keep rows and widgets through the exit animation.
        DispatchQueue.main.asyncAfter(deadline: .now() + options.animation.outroDuration + 0.1) { [weak self] in
            guard let self, !self.isActive, !self.earlyShown else { return }
            self.snapshot = .empty
            self.widgets = []
        }
        logger.log("Custom Notification Center closed (\(reason))", tag: "Panel")
    }

    /// Restore the native window before quitting so future banners cannot arrive off screen.
    func releaseForQuit() {
        stopClockShield()
        parkingGuard?.cancel()
        parkingGuard = nil
        guard isActive, let window, let home else { return finishClosing() }
        router.stop()
        Self.restore(window, home)
        isActive = false
        self.window = nil
        self.home = nil
        desiredOrigin = nil
    }

    /// Complete a pending native window restoration immediately when quitting.
    func finishClosing() {
        guard let going = goingHome else { return }
        going.work.cancel()
        goingHome = nil
        updateParkingGuard()
        Self.restore(going.window, going.home)
    }

    /// Puts Notification Center's window back, after any parking still queued.
    private static func restore(_ window: AXUIElement, _ home: CGPoint) {
        parkQueue.sync { _ = setPosition(window, home) }
    }

    /// Parking has a queue of its own, so it never waits behind a slower question to
    /// Notification Center: it puts its window back while opening, and any wait shows it.
    private nonisolated static let parkQueue = DispatchQueue(label: "com.notificationnanny.panel-park", qos: .userInteractive)

    /// Native opening/layout animations can reset the host while the main thread is reading
    /// the AX tree. Stop writing when it closes so a subsequent opening can create its host.
    func updateParkingGuard() {
        parkingGuard?.cancel()
        parkingGuard = nil
        guard isActive, let host = window, let target = desiredOrigin else { return }
        let timer = DispatchSource.makeTimerSource(queue: Self.parkQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
        timer.setEventHandler { Self.keep(host, at: target) }
        parkingGuard = timer
        timer.resume()
    }

    /// Reapply the parked position if Notification Center restores its host; `waiting` when what
    /// follows needs the window there already.
    func keepInPlace(waiting: Bool = false) {
        guard let window, let target = desiredOrigin else { return }
        let asked = ProcessInfo.processInfo.systemUptime
        if waiting {
            Self.parkQueue.sync { Self.keep(window, at: target, asked: asked) }
        } else {
            Self.parkQueue.async { Self.keep(window, at: target, asked: asked) }
        }
    }

    private nonisolated static func keep(_ window: AXUIElement, at target: CGPoint, asked: Double? = nil) {
        guard let p = window.point() else { return }
        guard hypot(p.x - target.x, p.y - target.y) > 1 else { return }
        setPosition(window, target)
        if timing {
            let waited = asked.map { Int((ProcessInfo.processInfo.systemUptime - $0) * 1000) } ?? 0
            FileHandle.standardError.write(Data("[park] moved back from (\(Int(p.x)),\(Int(p.y))) to y \(Int(target.y)), \(waited) ms after asking, uptime \(ProcessInfo.processInfo.systemUptime)\n".utf8))
        }
    }

    @discardableResult
    private nonisolated static func setPosition(_ window: AXUIElement, _ point: CGPoint) -> AXError {
        var p = point
        guard let value = AXValueCreate(.cgPoint, &p) else { return .failure }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    }

    private static func screen(atAXPoint p: CGPoint) -> NSScreen? {
        guard let primary = NSScreen.screens.first else { return nil }
        let appKit = NSPoint(x: p.x + 1, y: primary.frame.maxY - p.y - 1)
        return NSScreen.screens.first { $0.frame.contains(appKit) }
    }
}
