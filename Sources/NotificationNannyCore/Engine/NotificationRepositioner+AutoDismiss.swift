import AppKit
@preconcurrency import ApplicationServices

extension NotificationRepositioner {
    /// Whether a sweep saw every banner, so closed or expired IDs it misses are really gone. A
    /// collapsed stack lists only its top card, and a host macOS is recreating lists none; forgetting
    /// the rest then would bring them back once the stack opens or the host returns.
    static func listsEveryBanner(count: Int, hasCollapsedStack: Bool) -> Bool {
        count > 0 && !hasCollapsedStack
    }

    /// Arms dismissal by banner ID; returns false for legacy banners that require a timer per
    /// window.
    @discardableResult
    func armAutoDismiss(in window: AXUIElement) -> Bool {
        guard let delay = settings?.autoDismissSeconds, delay > 0 else { return true }
        let ids = banners(in: window).compactMap(\.id)
        guard !ids.isEmpty else { return false }
        dismissTimers.arm(ids, delay: delay) { [weak self] id in
            self?.expireBanner(id: id)
        }
        return true
    }

    /// Hide an expired banner without removing its notification from Notification Center.
    func expireBanner(id: String) {
        guard !expiredBannerIDs.contains(id) else { return }
        expiredBannerIDs.insert(id)
        logger.log("Auto-dismiss: banner off screen, kept in Notification Center", tag: "Banner")
        repositionVisibleWindows()
    }

    /// Only park the shared host once all its banners have expired or are hidden by their group.
    func allExpired(_ window: AXUIElement) -> Bool {
        let refs = banners(in: window)
        if settings?.hidesAnyBanners == true, !refs.isEmpty {
            return refs.allSatisfy { ref in
                ref.id.map { expiredBannerIDs.contains($0) || closedBannerIDs.contains($0) } == true
                    || isHiddenByGroup(ref, in: window)
            }
        }
        let ids = refs.compactMap(\.id)
        return !ids.isEmpty && ids.allSatisfy { expiredBannerIDs.contains($0) || closedBannerIDs.contains($0) }
    }

    nonisolated static let bannerActionQueue = DispatchQueue(label: "com.notificationnanny.banner-action",
                                                             qos: .userInitiated)

    /// The user closed a custom banner. Its slot leaves the pile now, through the pile's usual exit,
    /// instead of waiting for Notification Center to drop the real banner; that close runs off the
    /// main thread so a slow Notification Center cannot hold the pile up.
    func closeCustomBanner(id: String, element: AXUIElement) {
        closedBannerIDs.insert(id)
        // The sweep reads every banner; let the overlay's exit start first.
        DispatchQueue.main.async { [weak self] in self?.repositionVisibleWindows() }
        closeInBackground(id: id, element: element, reason: "Custom banner dismissed")
    }

    /// Clear All on a custom pile: every banner in it leaves at once and is closed for good.
    func clearCustomPile(_ banners: [(id: String, element: AXUIElement)]) {
        logger.log("Clear All on a pile of \(banners.count) custom banners", tag: "Banner")
        // Every overlay starts leaving now; the sweep that closes the pile reads every banner, so it
        // waits for the next turn instead of holding the exits up.
        for banner in banners {
            closedBannerIDs.insert(banner.id)
            customBannerManager.dismiss(key: overlayKey(banner.id))
        }
        DispatchQueue.main.async { [weak self] in self?.repositionVisibleWindows() }
        for banner in banners { closeInBackground(id: banner.id, element: banner.element, reason: "Cleared") }
    }

    private func closeInBackground(id: String, element: AXUIElement, reason: String) {
        nonisolated(unsafe) let banner = element
        Self.bannerActionQueue.async {
            let closed = banner.performCustomAction(namedAnyOf: NCActionNames.close)
                || banner.performCustomAction(namedAnyOf: NCActionNames.clearAll)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // A host macOS recreated has new elements; look the banner up by ID instead.
                if closed {
                    self.logger.log("\(reason) — closed the banner", tag: "Banner")
                } else {
                    self.closeBanner(id: id, reason: reason)
                }
            }
        }
    }

    /// Close a banner or clear its collapsed stack without moving the shared host.
    /// Returns false only if a live banner offers no close action; an absent banner counts as
    /// closed. Without `allowClearAll`, a banner collapsed into a stack is left alone.
    @discardableResult
    func closeBanner(id: String, reason: String, allowClearAll: Bool = true) -> Bool {
        guard let windows = ncWindows() else { return false }
        for window in windows {
            for banner in resolver.findBannerElements(in: window) where banner.identifier == id {
                // Collapsed stacks offer Clear All instead of Close; accept every system
                // translation.
                let closed = banner.performCustomAction(namedAnyOf: NCActionNames.close)
                    || (allowClearAll && banner.performCustomAction(namedAnyOf: NCActionNames.clearAll))
                if closed { closedBannerIDs.insert(id) }
                logger.log("\(reason) — \(closed ? "closed the banner" : "banner has no Close action")",
                           level: closed ? .info : .warn, tag: "Banner")
                return closed
            }
        }
        return true
    }

    func scheduleAutoDismiss(window: AXUIElement, info: RepositionTarget, generation gen: Int) {
        guard let delay = settings?.autoDismissSeconds, delay > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.isCurrentGeneration(gen, for: CFHash(window)) else { return }
            _ = self.nextGeneration(for: CFHash(window))
            self.dismissedKeys.insert(CFHash(window))
            self.hideOffscreen(window, atX: info.windowOrigin.x)
        }
    }

    /// Park legacy hosts permanently after dismissal; identified banners are closed individually.
    func retireUnderlyingWindow(_ window: AXUIElement) {
        let key = CFHash(window)
        let gen = nextGeneration(for: key)
        dismissedKeys.insert(key)
        let x = window.point()?.x ?? Self.parkPoint.x
        hideOffscreen(window, atX: x)
        for delay in [0.05, 0.2, 0.5, 1.0] as [Double] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.isCurrentGeneration(gen, for: key),
                      self.dismissedKeys.contains(key) else { return }
                self.hideOffscreen(window, atX: x)
            }
        }
    }
}
