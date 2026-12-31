import AppKit
@preconcurrency import ApplicationServices

/// A live Accessibility element for the host window search.
struct LiveAccessibilityNode: AccessibilityNode {
    let element: AXUIElement

    var role: String? { element.stringAttribute(kAXRoleAttribute as String) }
    var subrole: String? { element.stringAttribute(kAXSubroleAttribute as String) }
    var pid: pid_t {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : 0
    }
    var parent: LiveAccessibilityNode? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return LiveAccessibilityNode(element: ref as! AXUIElement)
    }
}

/// Lab stand in for a stale Notification Center: the window list reads as empty and each layout
/// change counts as an unreadable arrival.
enum StaleAccessibilityFake: String {
    case blind = "on"
    /// Also fails the hit test, so the ladder ends in the warning.
    case blindNoHit = "nohit"
}

/// How the engine sees Notification Center's banners, for Diagnostics.
package enum BannerVisibility: Equatable {
    case normal
    case suspect
    case viaHitTest
    case blind
}

extension NotificationRepositioner {
    package var bannerVisibility: BannerVisibility {
        if ncHealth.needsReport { return .blind }
        if ncHealth.hasFallbackHost { return .viaHitTest }
        return ncHealth.isTracking ? .suspect : .normal
    }

    /// Notification Center's window list, read as empty while the lab fake is on.
    func listedNCWindows() -> [AXUIElement]? {
        guard let ncApp else { return nil }
        if fakeStaleAccessibility != nil { return [] }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ncApp, kAXWindowsAttribute as CFString, &value) == .success
        else { return nil }
        return value as? [AXUIElement]
    }

    /// The listed windows plus the banner window when the list leaves it out: the one listed
    /// before, while it still answers, or else one found by hit testing. The hit tested one is
    /// dropped once the list shows a host again or it stops being a Notification Center window.
    func withFallbackHost(_ listed: [AXUIElement]) -> [AXUIElement] {
        let roles = listed.map { (role: $0.stringAttribute(kAXRoleAttribute as String),
                                  subrole: $0.stringAttribute(kAXSubroleAttribute as String)) }
        if NCAccessibilityHealth.listHasWindow(roles: roles).systemDialog {
            rememberedHost = zip(listed, roles).first { $0.1.role == "AXWindow" && $0.1.subrole == "AXSystemDialog" }?.0
            noteRememberedHostUse(false)
            dropFallbackHost(reason: "AXWindows lists the banner window again")
            return listed
        }
        if let host = answeringRememberedHost() {
            noteRememberedHostUse(true)
            let windows = zip(listed, roles).filter { $0.1.role == "AXWindow" }.map(\.0)
            return windows.contains { CFEqual($0, host) } ? windows : windows + [host]
        }
        guard let host = fallbackHost else { return listed }
        let node = LiveAccessibilityNode(element: host)
        guard node.pid == ncPid, node.role == "AXWindow" else {
            dropFallbackHost(reason: "the banner window found by hit testing is gone")
            return listed
        }
        // The placeholder must not count as a window stacked at the same anchor.
        let windows = zip(listed, roles).filter { $0.1.role == "AXWindow" }.map(\.0)
        return windows.contains { CFEqual($0, host) } ? windows : windows + [host]
    }

    /// Notification Center's windows as the engine handles them; every read goes through here so
    /// none misses a banner window AXWindows leaves out.
    func ncWindows() -> [AXUIElement]? {
        listedNCWindows().map(withFallbackHost)
    }

    /// The remembered banner window while it is still Notification Center's; forgotten otherwise.
    func answeringRememberedHost() -> AXUIElement? {
        guard let host = rememberedHost, fakeStaleAccessibility == nil else { return nil }
        let node = LiveAccessibilityNode(element: host)
        guard node.pid == ncPid, node.role == "AXWindow", node.subrole == "AXSystemDialog" else {
            rememberedHost = nil
            noteRememberedHostUse(false)
            return nil
        }
        return host
    }

    /// Learns the banner window from an event when no list has shown it yet, as after a launch on
    /// another desktop.
    func rememberHost(from element: AXUIElement) {
        guard rememberedHost == nil, ncPid > 0 else { return }
        let found = NCAccessibilityHealth.hostWindow(above: LiveAccessibilityNode(element: element), ncPid: ncPid)
        if let found {
            rememberedHost = found.element
            logger.log("Learned Notification Center's banner window from a layout change", tag: "AX")
        }
    }

    private func noteRememberedHostUse(_ using: Bool) {
        guard using != readsRememberedHost else { return }
        readsRememberedHost = using
        logger.log(using ? "AXWindows leaves out the banner window, likely on another desktop; reading it directly"
                         : "AXWindows lists the banner window again", tag: "AX")
    }

    /// Ends an episode when a sweep placed a banner from a window the list itself returned.
    func noteSweepTargets(_ targets: [(AXUIElement, RepositionTarget)]) {
        guard ncHealth.isTracking else { return }
        let listedBanner = targets.contains { window, target in
            let isHost = target.windowSize.width > 700 || target.windowSize.height > 400
            return isHost && !(fallbackHost.map { CFEqual($0, window) } ?? false)
        }
        if listedBanner { noteBannerSeen() }
    }

    /// A banner was read normally; clears any stale Accessibility state.
    func noteBannerSeen(in window: AXUIElement? = nil) {
        guard ncHealth.isTracking else { return }
        if let window, let host = fallbackHost, CFEqual(window, host) { return }
        let wasBlind = ncHealth.isBlind
        ncHealth.bannerSeen()
        fallbackHost = nil
        if wasBlind {
            logger.log("Notification Center exposes its banners to Accessibility again; stale state cleared", tag: "AX")
        }
        publishBannerVisibility()
    }

    func dropFallbackHost(reason: String) {
        guard fallbackHost != nil else { return }
        fallbackHost = nil
        ncHealth.fallbackHostLost()
        logger.log("Stopped using the banner window found by hit testing: \(reason)", tag: "AX")
        publishBannerVisibility()
    }

    func dropFallbackHostIfDestroyed(_ element: AXUIElement) {
        guard let host = fallbackHost, CFEqual(host, element) else { return }
        dropFallbackHost(reason: "the banner window found by hit testing is gone")
    }

    /// Feeds an arrival that exhausted the readiness gate to the detector; returns true when a
    /// recovery step ran, after which the arrival must not be handled further.
    func noteUnreadableArrival(_ element: AXUIElement) -> Bool {
        let role = element.stringAttribute(kAXRoleAttribute as String)
        let subrole = element.stringAttribute(kAXSubroleAttribute as String)
        guard NCAccessibilityHealth.isPlaceholder(role: role, subrole: subrole) else { return false }
        // Sweeps already read the remembered banner window; nothing to recover.
        if answeringRememberedHost() != nil { return false }
        let hostOnScreen = ncHostOnScreen()
        let listed = listedNCWindows() ?? []
        let summary = NCAccessibilityHealth.listHasWindow(roles: listed.map {
            (role: $0.stringAttribute(kAXRoleAttribute as String),
             subrole: $0.stringAttribute(kAXSubroleAttribute as String))
        })
        let before = ncHealth.failures.count
        let started = ncHealth.recordFailure(at: Date(), hostOnScreen: hostOnScreen, listHasWindow: summary.window)
        if ncHealth.failures.count > before {
            logger.log("Banner arrived as an unreadable \(role ?? "unknown") element with no subrole while Notification Center's banner window is on screen; AXWindows lists \(listed.count) element(s), \(summary.window ? "a window among them" : "none a window")", level: .warn, tag: "AX")
        }
        if started {
            logger.log("Notification Center's Accessibility looks stale: banners are on screen but can't be read", level: .warn, tag: "AX")
        }
        return runRecoveryLadder()
    }

    /// Takes the remaining steps in order until one may have helped; returns whether any ran.
    private func runRecoveryLadder() -> Bool {
        let heldSpot = heldBannerSpot()
        var ran = false
        while let step = ncHealth.nextStep() {
            ran = true
            switch step {
            case .reattach:
                logger.log("Stale Accessibility, step 1 of 3: reattaching to Notification Center", level: .warn, tag: "AX")
                startObserving()
                guard ncHealth.isBlind else { break }
                if listSummary().systemDialog {
                    logger.log("Notification Center lists its banner window again after reattaching; waiting for the next banner", tag: "AX")
                    publishBannerVisibility()
                    return true
                }
                logger.log("Reattaching didn't help: AXWindows still lists no banner window", level: .warn, tag: "AX")
            case .discover:
                logger.log("Stale Accessibility, step 2 of 3: looking for the banner window by hit testing", level: .warn, tag: "AX")
                if discoverHostByHitTest(extra: heldSpot.map { [$0] } ?? []) {
                    publishBannerVisibility()
                    return true
                }
            case .report:
                logger.log("Stale Accessibility, step 3 of 3: banners can't be found; the menu shows a warning until Notification Center exposes them again", level: .error, tag: "AX")
            }
        }
        publishBannerVisibility()
        return ran
    }

    private func listSummary() -> (window: Bool, systemDialog: Bool) {
        NCAccessibilityHealth.listHasWindow(roles: (listedNCWindows() ?? []).map {
            (role: $0.stringAttribute(kAXRoleAttribute as String),
             subrole: $0.stringAttribute(kAXSubroleAttribute as String))
        })
    }

    /// Hit tests where banners arrive and walks up to Notification Center's host window.
    private func discoverHostByHitTest(extra: [CGPoint]) -> Bool {
        if listSummary().systemDialog {
            logger.log("Hit testing skipped: AXWindows lists a banner window", tag: "AX")
            return true
        }
        if fakeStaleAccessibility == .blindNoHit {
            logger.log("Hit testing found no Notification Center banner window (lab: hit testing off)", level: .warn, tag: "AX")
            return false
        }
        let screens = NSScreen.screens
        guard let primary = screens.first else { return false }
        var displays = [primary.frame]
        if let main = NSScreen.main, main.frame != primary.frame { displays.append(main.frame) }
        let points = NCAccessibilityHealth.probePoints(displays: displays, primaryHeight: primary.frame.height,
                                                       extra: extra)
        let systemWide = AXUIElementCreateSystemWide()
        for point in points {
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit) == .success,
                  let hit,
                  let host = NCAccessibilityHealth.hostWindow(above: LiveAccessibilityNode(element: hit),
                                                              ncPid: ncPid)?.element else { continue }
            fallbackHost = host
            ncHealth.fallbackHostFound()
            logger.log("Found Notification Center's banner window by hit testing at (\(Int(point.x)), \(Int(point.y))); handling banners through it while AXWindows stays stale", tag: "AX")
            burstReposition()
            return true
        }
        logger.log("Hit testing at \(points.count) point(s) found no Notification Center banner window", level: .warn, tag: "AX")
        return false
    }

    /// Where the default placement holds a banner, when one is held there now.
    private func heldBannerSpot() -> CGPoint? {
        guard customBannerManager.hasActive || !lastSelfSetPositions.isEmpty, let settings,
              let screen = settings.resolvedTargetScreen() ?? NSScreen.main else { return nil }
        let placement = settings.placement(forGroupID: nil, screen: screen)
        let size = Self.bannerSize
        let origin = placement.position.axStackOrigin(stackSize: size, screen: screen,
                                                      xOffset: CGFloat(placement.xOffset),
                                                      yOffset: CGFloat(placement.yOffset))
        return CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
    }

    private func ncHostOnScreen() -> Bool {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        return NCAccessibilityHealth.hasOnScreenHost(windowInfo: info, ncPid: ncPid,
                                                     screenSizes: NSScreen.screens.map(\.frame.size))
    }

    private func publishBannerVisibility() {
        let unreadable = ncHealth.needsReport
        if bannersUnreadable != unreadable { bannersUnreadable = unreadable }
    }

    // MARK: Lab

    /// Lab runs toggle the fake with the distributed notification
    /// com.notificationnanny.lab.staleAccessibility and object on, nohit or off.
    func registerStaleAccessibilityLab() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.notificationnanny.lab.staleAccessibility"), object: nil, queue: .main
        ) { [weak self] note in
            let mode = note.object as? String
            Task { @MainActor [weak self] in self?.setStaleAccessibilityFake(mode.flatMap(StaleAccessibilityFake.init)) }
        }
    }

    private func setStaleAccessibilityFake(_ fake: StaleAccessibilityFake?) {
        fakeStaleAccessibility = fake
        logger.log("Lab: stale Accessibility fake \(fake?.rawValue ?? "off")", tag: "AX")
        burstReposition()
    }

    /// Stands in for the placeholder arrival a stale Notification Center sends with each banner.
    func fakeUnreadableArrival() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self, self.fakeStaleAccessibility != nil, let ncApp = self.ncApp else { return }
            self.logger.log("Readiness gate exhausted after 3 retries (lab fake)", tag: "Banner")
            _ = self.noteUnreadableArrival(ncApp)
        }
    }
}
