import AppKit
@preconcurrency import ApplicationServices

extension NotificationRepositioner {
    /// Use AXExpanded or Edit Widgets to detect the panel; the latter appears earlier during
    /// opening.
    /// A notification list also hosts banner piles, and focus persists after closing.
    /// Fall back to focus only on releases without AXExpanded.
    func isNCPanelOpen(_ window: AXUIElement) -> Bool {
        switch ncExpandedState() {
        case .open: return true
        case .closed: return Self.containsPanelContent(window)
        case .unsupported: return Self.containsPanelContent(window) || isNCFocusedWindow(window)
        }
    }

    enum NCExpandedState { case open, closed, unsupported }

    func ncExpandedState() -> NCExpandedState {
        guard let app = ncApp else { return .unsupported }
        var expanded: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXExpanded" as CFString, &expanded) == .success,
              let value = expanded as? Bool else { return .unsupported }
        return value ? .open : .closed
    }

    /// Cheap native expansion check for each follow frame.
    func isNCExpanded() -> Bool { ncExpandedState() == .open }

    private func isNCFocusedWindow(_ window: AXUIElement) -> Bool {
        guard let app = ncApp else { return false }
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused) == .success,
              let focused else { return false }
        return CFEqual(focused, window)
    }

    /// Preserve native placement when panel movement is disabled; otherwise align with the banner
    /// screen.
    /// The native size cannot be changed, so moving to a smaller screen can clip the bottom.
    func placePanel(_ window: AXUIElement, size: CGSize, from current: CGPoint, bannerScreen: NSScreen) {
        guard settings?.avoidNCPanel == false, let primary = NSScreen.screens.first else { return }
        nativePiles.removeValue(forKey: CFHash(window))
        func axTopLeft(_ screen: NSScreen) -> CGPoint {
            CGPoint(x: screen.frame.minX, y: primary.frame.maxY - screen.frame.maxY)
        }
        let target = axTopLeft(bannerScreen)
        let onTarget = hypot(current.x - target.x, current.y - target.y) <= 1
            || hypot(current.x + size.width - bannerScreen.frame.maxX, current.y - target.y) <= 1
        guard !onTarget else { return }
        // The panel sits at the window's top right; line that corner up with the screen's.
        let origin = CGPoint(x: bannerScreen.frame.maxX - size.width, y: target.y)
        setWindowPosition(window, to: origin)
        lastSelfSetPositions[CFHash(window)] = origin
        logger.log("Notification Center panel opened — moved to the banners' screen", tag: "Banner")
    }

    private static let panelOnlyIdentifiers: Set<String> = ["widget-editor-button"]

    /// Stop traversal at banners because panel markers sit above them.
    private static func containsPanelContent(_ el: AXUIElement, depth: Int = 0) -> Bool {
        guard depth < 7 else { return false }
        if let id = el.stringAttribute(kAXIdentifierAttribute as String), panelOnlyIdentifiers.contains(id) {
            return true
        }
        if let sub = el.stringAttribute(kAXSubroleAttribute as String), AppNameResolver.bannerSubroles.contains(sub) {
            return false
        }
        return el.children().contains { containsPanelContent($0, depth: depth + 1) }
    }
}
