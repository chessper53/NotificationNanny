import AppKit
@preconcurrency import ApplicationServices

extension NotificationRepositioner {
    /// Points per frame: 8 at 60 Hz gives 480 pt/s.
    private static let maxFollowStep: CGFloat = 8

    /// A native pile as the last sweep placed it, for following between sweeps.
    struct NativePile {
        let window: AXUIElement
        let placement: ScreenPlacement
        let screen: NSScreen
        var banners: [AXUIElement]
        /// Last lowest banner; a change triggers a glide to the new resting place.
        var lowest: AXUIElement? = nil
        var gliding = false
    }

    /// Follow native pile motion each frame to keep the anchored bottom steady throughout the
    /// slide.
    func followPiles(for duration: Double) {
        followUntil = max(followUntil, ProcessInfo.processInfo.systemUptime + duration)
        guard followTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.followTick() }
        }
        timer.resume()
        followTimer = timer
    }

    private func followTick() {
        let started = DispatchTime.now().uptimeNanoseconds
        defer { nnTiming("follow", Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000) }
        // Finish any active glide even after the follow interval ends.
        guard ProcessInfo.processInfo.systemUptime < followUntil || followMoved, !nativePiles.isEmpty else {
            followTimer?.cancel()
            followTimer = nil
            return
        }
        // The panel opens inside the pile's window; following the pile would drag it along.
        if isNCExpanded() {
            nativePiles.removeAll()
            return
        }
        followMoved = false
        for key in Array(nativePiles.keys) { followPile(key) }
    }

    /// Anchor bottom and middle positions to the lowest banner, independent of new banners sliding
    /// in above it.
    private func followPile(_ key: CFHashCode) {
        guard var pile = nativePiles[key] else { return }
        switch pile.placement.position {
        case .topLeft, .topCenter, .topRight: return
        default: break
        }
        func frames() -> [CGRect]? {
            var result: [CGRect] = []
            for el in pile.banners {
                guard let p = el.point(), let s = el.size() else { return nil }
                result.append(CGRect(origin: p, size: s))
            }
            return result.isEmpty ? nil : result
        }
        var current = frames()
        if current == nil {
            // A banner left or arrived since the sweep; read the pile again.
            pile.banners = resolver.findBannerElements(in: pile.window)
            nativePiles[key] = pile
            current = frames()
        }
        guard let rects = current, let first = rects.first,
              let lowestIndex = rects.indices.max(by: { rects[$0].maxY < rects[$1].maxY }),
              let host = pile.window.point() else { return }
        let lowest = rects[lowestIndex].maxY
        // Track motion exactly while the lowest banner is unchanged; glide when a new lowest
        // changes the anchor.
        let lowestBanner = pile.banners[lowestIndex]
        if let previous = pile.lowest, !CFEqual(previous, lowestBanner) { pile.gliding = true }
        pile.lowest = lowestBanner
        defer { nativePiles[key] = pile }
        var width = first.width
        if width > Self.maxBannerWidth { width = Self.bannerSize.width }
        let height = lowest - first.minY
        let target = pile.placement.position.axStackOrigin(
            stackSize: CGSize(width: width, height: height), screen: pile.screen,
            xOffset: CGFloat(pile.placement.xOffset), yOffset: CGFloat(pile.placement.yOffset))
        let dy = (target.y + height - lowest).rounded()
        if abs(dy) <= Self.maxFollowStep { pile.gliding = false }
        guard abs(dy) >= 1 else { return }
        let step = pile.gliding ? max(-Self.maxFollowStep, min(Self.maxFollowStep, dy)) : dy
        setWindowPosition(pile.window, to: CGPoint(x: host.x, y: host.y + step))
        followMoved = true
    }

    /// Move new windows and settings edits immediately; followPile handles vertical motion of
    /// existing piles.
    func placeNative(_ window: AXUIElement, at t: RepositionTarget) {
        if !placingFromSettings, nativePiles[CFHash(window)] != nil, let current = window.point(),
           Self.followsInsteadOfPlacing(position: t.placement.position, current: current, target: t.windowOrigin,
                                        parked: Self.isParked(current, size: window.size() ?? t.windowSize)) {
            rememberNativePile(window, target: t)
            followPiles(for: 0.4)
            return
        }
        setWindowPosition(window, to: t.windowOrigin)
        rememberNativePile(window, target: t)
    }

    /// Whether a native pile that slid vertically is left to the follow timer instead of being
    /// placed. Only the bottom and middle anchors follow, and a parked window, as auto dismiss
    /// leaves it at its own X, must be brought back first or a new banner in it stays off screen.
    static func followsInsteadOfPlacing(position: NotificationPosition, current: CGPoint, target: CGPoint,
                                        parked: Bool) -> Bool {
        switch position {
        case .topLeft, .topCenter, .topRight: return false
        default: break
        }
        return !parked && abs(current.x - target.x) < 1 && abs(current.y - target.y) > maxFollowStep
    }

    /// Remember shared hosts only; preserve the lowest banner and active glide across sweeps.
    private func rememberNativePile(_ window: AXUIElement, target t: RepositionTarget) {
        let key = CFHash(window)
        guard t.windowSize.width > 700 || t.windowSize.height > 400, !isNCPanelOpen(window) else {
            nativePiles.removeValue(forKey: key)
            return
        }
        var pile = NativePile(window: window, placement: t.placement, screen: t.screen,
                              banners: banners(in: window).map(\.element))
        pile.lowest = nativePiles[key]?.lowest
        pile.gliding = nativePiles[key]?.gliding ?? false
        nativePiles[key] = pile
    }
}
