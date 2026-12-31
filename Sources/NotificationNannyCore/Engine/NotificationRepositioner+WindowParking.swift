import AppKit
@preconcurrency import ApplicationServices

extension NotificationRepositioner {
    /// Restore pending panel and banner hosts before quitting so later notifications remain
    /// visible.
    package func prepareForQuit() {
        panelTakeover.releaseForQuit()
        guard let ncApp else { return }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ncApp, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return }
        let screens = Self.axScreenFrames
        for window in windows where !isProtectedWidget(window) {
            guard let p = window.point(), let size = window.size(),
                  let home = Self.homeOrigin(forParked: p, size: size, screens: screens) else { continue }
            setWindowPosition(window, to: home)
            logger.log("Quitting — put Notification Center's window back from (\(Int(p.x)),\(Int(p.y))) to (\(Int(home.x)),\(Int(home.y)))", tag: "AX")
        }
    }

    /// Restore a parked host to the screen at its x position, or the main screen if x is parked
    /// too.
    /// AX coordinates may be negative for visible screens; reject only hosts outside every screen.
    static func homeOrigin(forParked p: CGPoint, size: CGSize, screens: [CGRect]) -> CGPoint? {
        let frame = CGRect(origin: p, size: CGSize(width: max(size.width, 1), height: max(size.height, 1)))
        // A single visible pixel row still counts as parked for widget capture.
        let onScreen = screens.contains { s in
            let i = s.intersection(frame)
            return !i.isNull && i.width >= 8 && i.height >= 8
        }
        guard !onScreen, let main = screens.first else { return nil }
        let across = screens.first { p.x >= $0.minX && p.x < $0.maxX }
        let screen = across ?? main
        return CGPoint(x: screen.minX, y: screen.minY)
    }

    /// Every screen's frame in AX coordinates (top left origin of the main display).
    private static var axScreenFrames: [CGRect] {
        guard let primary = NSScreen.screens.first else { return [] }
        return NSScreen.screens.map { CGRect(x: $0.frame.minX, y: primary.frame.maxY - $0.frame.maxY,
                                             width: $0.frame.width, height: $0.frame.height) }
    }

    @discardableResult
    func setWindowPosition(_ window: AXUIElement, to point: CGPoint) -> CGPoint {
        var p = point
        guard let value = AXValueCreate(.cgPoint, &p) else { return point }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        let actual = window.point() ?? point
        let key = CFHash(window)
        lastSelfSetPositions[key] = actual
        lastRepositionAt[key] = Date()
        return actual
    }

    @discardableResult
    func hideOffscreen(_ window: AXUIElement, atX x: CGFloat) -> CGPoint {
        if isProtectedWidget(window) {
            logger.log("Refused to park a desktop widget off-screen — left it in place", level: .warn, tag: "Widget")
            return window.point() ?? .zero
        }
        return setWindowPosition(window, to: CGPoint(x: x, y: -9999))
    }

    func isProtectedWidget(_ window: AXUIElement) -> Bool {
        settings?.protectDesktopWidgets == true && findBannerElement(in: window) == nil
    }
}
