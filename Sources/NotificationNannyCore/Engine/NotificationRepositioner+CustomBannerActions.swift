import AppKit
@preconcurrency import ApplicationServices

extension NotificationRepositioner {
    /// Mirrors the native banner menu through NCMenus and keeps the banner visible while in use.
    func bannerMenu(id: String) -> BannerMenuSource {
        BannerMenuSource(
            items: { [weak self] withAppActions, done in
                guard let self, let el = self.bannerElement(id: id), let window = Self.window(of: el) else { return }
                self.interactingBanners.insert(id)
                self.customBannerManager.holdOpen(key: self.overlayKey(id))
                let appActions = NotificationActions.appActions(of: el)
                NCMenus.read(of: NCMenus.target(of: el), in: window, logger: self.logger) { [weak self] items in
                    // The menu shows until it closes; then the banner times out again unless a
                    // chosen action is still in use.
                    defer { self?.endInteractionIfIdle(id) }
                    guard var items else { return }
                    if !withAppActions { items = NCMenuFilter.withoutAppActions(items, appActions: appActions) }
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

    private func bannerElement(id: String) -> AXUIElement? {
        guard let windows = ncWindows() else { return nil }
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
        actingBanners.insert(id)
        let performed = bannerActions.perform(name, id: id, on: el) { [weak self] opensReply in
            guard let self else { return }
            self.actingBanners.remove(id)
            self.refreshBannerContent(id: id)
            if opensReply {
                self.replyingBanners.insert(id)
                self.mirrorBannerReplies()
            } else {
                self.endInteraction(id)
            }
        }
        if !performed {
            actingBanners.remove(id)
            logger.log("Banner action \(name) not offered by the notification; it offers \(NotificationActions.appActions(of: el))",
                       level: .warn, tag: "Custom")
            endInteraction(id)
        }
    }

    /// The banner is no longer in use: it times out again with the time it had left.
    func endInteraction(_ id: String) {
        interactingBanners.remove(id)
        replyingBanners.remove(id)
        bannerActions.forget(id)
        customBannerManager.release(key: overlayKey(id))
    }

    /// After a menu closes: nothing chosen from it is still running or typing.
    private func endInteractionIfIdle(_ id: String) {
        guard !actingBanners.contains(id), !replyingBanners.contains(id) else { return }
        endInteraction(id)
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
                    if NotificationActions.replyField(in: el) != nil {
                        replying = true
                    } else if self.replyingBanners.contains(id) {
                        // The reply was sent or closed.
                        self.endInteraction(id)
                    }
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
