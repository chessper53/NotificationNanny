import AppKit
@preconcurrency import ApplicationServices
import os

private let log = Logger(subsystem: "com.notificationnanny", category: "repositioner")

extension NotificationRepositioner {
    func sameAnchor(_ a: RepositionTarget, _ b: RepositionTarget) -> Bool {
        a.screen.displayID == b.screen.displayID && a.placement.position == b.placement.position
    }

    static let bannerSize = CGSize(width: 372, height: 100)
    static let maxBannerWidth: CGFloat = 480
    /// Taller AX banner readings are the host window, not a banner.
    static let maxBannerHeight: CGFloat = 600
    private static let bannerInsetFromTopRight = CGPoint(x: 14, y: 14)
    private static let stackGap: CGFloat = 8
    static let parkPoint = CGPoint(x: -9999, y: 0)

    struct RepositionTarget {
        let windowOrigin: CGPoint
        let windowSize: CGSize
        let placement: ScreenPlacement
        let screen: NSScreen
        let bannerOffsetInWindow: CGPoint
        let bannerSize: CGSize
    }

    /// Screen priority: group override, followed active screen, global override, then fallback.
    func bannerScreen(forced: NSScreen?, settings: any NotificationSettingsProviding,
                              fallback: @autoclosure () -> NSScreen?) -> NSScreen? {
        if let forced { return forced }
        if settings.followActiveScreen, let active = Self.activeScreen() { return active }
        return settings.resolvedTargetScreen() ?? fallback()
    }

    func targetOrigin(for window: AXUIElement, stackIndex: Int = 0) -> RepositionTarget? {
        guard let settings, settings.isActive else {
            log.debug("targetOrigin: skipped — disabled or snoozed")
            return nil
        }
        guard !dismissedKeys.contains(CFHash(window)) else {
            log.debug("targetOrigin: skipped — window was auto-dismissed")
            return nil
        }
        // Parked behind the custom Notification Center; placing it would bring the real panel back.
        guard !panelTakeover.owns(window) else { return nil }
        let testGroupID = effectiveTestGroup(for: window)
        if isPausedByEnvironment() {
            log.debug("targetOrigin: skipped — Focus/DND or screen sharing active")
            return nil
        }

        let size   = window.size() ?? .zero
        let oldPos = window.point() ?? .zero

        log.debug("targetOrigin: window size=\(size.width, format: .fixed(precision: 0))×\(size.height, format: .fixed(precision: 0)) pos=(\(oldPos.x, format: .fixed(precision: 0)),\(oldPos.y, format: .fixed(precision: 0)))")

        let appNameStr: String?
        if testGroupID == nil {
            appNameStr = appName(for: window)
            if let appNameStr { settings.recordAppName(appNameStr) }
        } else {
            appNameStr = nil
        }

        let groupScreen = testGroupID != nil
            ? settings.resolvedTargetScreen(forGroupID: testGroupID!)
            : settings.resolvedTargetScreen(for: appNameStr)

        guard let screen = bannerScreen(forced: groupScreen, settings: settings,
                                        fallback: screenContainingAxPoint(oldPos) ?? NSScreen.main) else { return nil }

        let placement: ScreenPlacement
        if let testGroup = testGroupID {
            placement = settings.placement(forGroupID: testGroup, screen: screen)
        } else {
            placement = settings.placement(for: appNameStr, screen: screen)
        }

        let isOverlay = size.width > 700 || size.height > 400
        let bannerOffset: CGPoint
        let bannerSz: CGSize
        var stackHeight: CGFloat = 0

        if isOverlay {
            guard let bannerEl = findBannerElement(in: window) else {
                log.info("targetOrigin: skipped — large window, no banner child (NC panel/widget)")
                logSkippedOnce(window, reason: "Large NC window with no recognised banner child",
                              tag: "Banner", size: size, pos: oldPos)
                return nil
            }
            // Lazily, and at most once: it is a call into Notification Center.
            var panelAnswer: Bool?
            func isPanel() -> Bool {
                if let panelAnswer { return panelAnswer }
                let answer = isNCPanelOpen(window)
                panelAnswer = answer
                return answer
            }
            // Do not position a panel as a banner; both share the same host.
            if isPanel() {
                placePanel(window, size: size, from: oldPos, bannerScreen: screen)
                return nil
            }
            var bSz = bannerEl.size() ?? Self.bannerSize
            if bSz.width > Self.maxBannerWidth { bSz.width = Self.bannerSize.width }
            if bSz.height > Self.maxBannerHeight { bSz.height = Self.bannerSize.height }
            let offsetX = size.width - bSz.width - Self.bannerInsetFromTopRight.x
            var offsetY = Self.bannerInsetFromTopRight.y
            // The pile's top, which is not always its first banner; see pileTop.
            let pileTopY = isPanel() ? bannerEl.point()?.y : Self.pileTop(above: bannerEl)
            if let pileTopY {
                offsetY = pileTopY - oldPos.y
            }
            bannerOffset = CGPoint(x: offsetX, y: offsetY)
            bannerSz = bSz

            // Place the whole pile so lower banners stay within the screen.
            // Panel history uses the same subroles but must not count toward the pile.
            stackHeight = bSz.height
            if !isPanel(), let top = pileTopY {
                let banners = banners(in: window)
                let lowestBottom = banners.compactMap { ref -> CGFloat? in
                    guard let p = ref.element.point(), let s = ref.element.size(),
                          s.height <= Self.maxBannerHeight else { return nil }
                    return p.y + s.height
                }.max() ?? top + bSz.height
                stackHeight = max(bSz.height, lowestBottom - top)
                if banners.count != lastLoggedHostBannerCount {
                    lastLoggedHostBannerCount = banners.count
                    if banners.count > 1 {
                        logger.log("\(banners.count) banners up together, \(Int(stackHeight))pt tall — placing them as one pile", tag: "Banner")
                    }
                }
            }
        } else {
            if settings.protectDesktopWidgets, findBannerElement(in: window) == nil {
                log.info("targetOrigin: skipped — small window, no banner subrole (desktop widget)")
                logSkippedOnce(window, reason: "Protected desktop widget, left in place",
                              tag: "Widget", size: size, pos: oldPos)
                return nil
            }
            bannerOffset = .zero; bannerSz = size
            stackHeight = size.height
        }

        let stackDirection: CGFloat = placement.position.stacksUpward ? -1 : 1
        let stackYOffset = stackDirection * CGFloat(stackIndex) * (bannerSz.height + Self.stackGap)
        let bannerTarget = placement.position.axStackOrigin(
            stackSize: CGSize(width: bannerSz.width, height: stackHeight), screen: screen,
            xOffset: CGFloat(placement.xOffset), yOffset: CGFloat(placement.yOffset) + stackYOffset)
        let origin = CGPoint(x: bannerTarget.x - bannerOffset.x, y: bannerTarget.y - bannerOffset.y)

        log.debug("targetOrigin: → (\(origin.x, format: .fixed(precision: 0)),\(origin.y, format: .fixed(precision: 0))) \(placement.position.rawValue, privacy: .public) screen=\(screen.displayID, privacy: .public)")
        return RepositionTarget(windowOrigin: origin, windowSize: size, placement: placement, screen: screen,
                                bannerOffsetInWindow: bannerOffset, bannerSize: bannerSz)
    }

    private static func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
    }

    private func screenContainingAxPoint(_ axPoint: CGPoint) -> NSScreen? {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let nsPoint = CGPoint(x: axPoint.x, y: primaryHeight - axPoint.y)
        return NSScreen.screens.first { $0.frame.contains(nsPoint) }
    }

    /// Measure from the highest list row, including expanded stack headers above the first banner.
    private static func pileTop(above banner: AXUIElement) -> CGFloat? {
        let own = banner.point()?.y
        var parentRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(banner, kAXParentAttribute as CFString, &parentRef) == .success,
              let parentRef, CFGetTypeID(parentRef) == AXUIElementGetTypeID() else { return own }
        let list = parentRef as! AXUIElement
        guard list.stringAttribute(kAXIdentifierAttribute as String) == "AXNotificationListItems" else { return own }
        let rows = list.children().compactMap { $0.point()?.y }
        return rows.min() ?? own
    }

    private func logSkippedOnce(_ window: AXUIElement, reason: String, tag: String, size: CGSize, pos: CGPoint) {
        let key = CFHash(window)
        guard !loggedSkippedKeys.contains(key) else { return }
        loggedSkippedKeys.insert(key)
        let subrole = window.stringAttribute(kAXSubroleAttribute as String) ?? "none"
        logger.log("\(reason) — \(Int(size.width))×\(Int(size.height)) at (\(Int(pos.x)),\(Int(pos.y))), subrole=\(subrole)", level: .debug, tag: tag)
    }
}
