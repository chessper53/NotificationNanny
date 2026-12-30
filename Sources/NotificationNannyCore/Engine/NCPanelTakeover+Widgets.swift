import AppKit
@preconcurrency import ApplicationServices

extension NCPanelTakeover {
    var showsWidgets: Bool {
        options.widgets && ScreenRecordingPermission.shared.isGranted
    }

    /// Each widget with its frame in Notification Center's window; AX only, safe off the main
    /// thread.
    nonisolated static func widgetFrames(in window: AXUIElement) -> [(String, AXUIElement, CGRect)] {
        guard let origin = window.point() else { return [] }
        var found: [(String, AXUIElement)] = []
        collectWidgets(in: window, into: &found)
        return found.compactMap { id, el in
            guard let p = el.point(), let size = el.size() else { return nil }
            return (id, el, CGRect(x: p.x - origin.x, y: p.y - origin.y, width: size.width, height: size.height))
        }
    }

    func applyWidgets(_ found: [(String, AXUIElement, CGRect)]) {
        // Keep missing widgets for one second while a resize temporarily removes them from AX.
        let now = ProcessInfo.processInfo.systemUptime
        if found.isEmpty, !widgets.isEmpty {
            if widgetsMissingSince == nil { widgetsMissingSince = now }
            if now - (widgetsMissingSince ?? now) < 1 { return }
        }
        widgetsMissingSince = nil
        let previous = Dictionary(widgets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var next: [NCWidget] = []
        var elements: [String: AXUIElement] = [:]
        for (id, el, frame) in found {
            // A menu lifts a duplicate widget with the same identifier; keep the one at its
            // original position.
            if let i = next.firstIndex(where: { $0.id == id }) {
                if Self.timing {
                    FileHandle.standardError.write(Data("[widgets] \(id.prefix(40)) twice, at \(Int(next[i].frameInWindow.minY)) and \(Int(frame.minY))\n".utf8))
                }
                if previous[id]?.frameInWindow != frame { continue }
                next[i].frameInWindow = frame
                elements[id] = el
                continue
            }
            next.append(NCWidget(id: id, frameInWindow: frame, image: previous[id]?.image ?? widgetImages[id]))
            elements[id] = el
            // Delay capture while a resized widget redraws.
            if let before = previous[id]?.frameInWindow.size, before != frame.size {
                widgetCaptureHold = max(widgetCaptureHold, now + 0.9)
            }
        }
        widgetElements = elements
        if next.map(\.id) != widgets.map(\.id) || next.map(\.frameInWindow) != widgets.map(\.frameInWindow) {
            widgets = next
        }
    }

    /// Collect panel widgets only; desktop widgets live in separate windows.
    private nonisolated static func collectWidgets(in el: AXUIElement, into found: inout [(String, AXUIElement)], depth: Int = 0) {
        guard depth < 10 else { return }
        if let id = el.identifier, id.hasPrefix("widget-local:") {
            found.append((id, el))
            return
        }
        if el.identifier == "AXNotificationListItems" { return }
        for child in el.children() { collectWidgets(in: child, into: &found, depth: depth + 1) }
    }

    /// The part of Notification Center's window that draws something: the panel's column.
    private func panelContentRect() -> CGRect? {
        guard let window, let origin = window.point(),
              let scroll = Self.find(in: window, depth: 0, { $0.stringAttribute(kAXRoleAttribute as String) == (kAXScrollAreaRole as String) })
        else { return nil }
        let frames = scroll.children().compactMap { el -> CGRect? in
            guard let p = el.point(), let s = el.size(), s.width > 0, s.height > 0 else { return nil }
            return CGRect(x: p.x - origin.x, y: p.y - origin.y, width: s.width, height: s.height)
        }
        return frames.dropFirst().reduce(frames.first) { $0?.union($1) }
    }

    nonisolated static func find(in el: AXUIElement, depth: Int, _ match: (AXUIElement) -> Bool) -> AXUIElement? {
        guard depth < 6 else { return nil }
        if match(el) { return el }
        for child in el.children() {
            if let found = find(in: child, depth: depth + 1, match) { return found }
        }
        return nil
    }

    /// Park above the highest screen with one empty pixel row visible so widgets still render.
    /// `screens` uses AX coordinates.
    static func drawnOffScreen(windowSize: CGSize, screens: [CGRect]) -> CGPoint? {
        guard windowSize.height > 1, let top = screens.min(by: { $0.minY < $1.minY }) else { return nil }
        let origin = CGPoint(x: top.minX, y: top.minY - windowSize.height + 1)
        let hidden = CGRect(x: origin.x, y: origin.y, width: windowSize.width, height: windowSize.height - 1)
        let seen = screens.contains { s in
            let i = s.intersection(hidden)
            return !i.isNull && i.width > 0 && i.height > 0
        }
        return seen ? nil : origin
    }

    /// Every screen's frame in AX coordinates (top left origin of the main display).
    private static var axScreens: [CGRect] {
        guard let primary = NSScreen.screens.first else { return [] }
        return NSScreen.screens.map { CGRect(x: $0.frame.minX, y: primary.frame.maxY - $0.frame.maxY,
                                             width: $0.frame.width, height: $0.frame.height) }
    }

    /// Align the native column under ours for a real widget click.
    private func underOurs() -> CGPoint? {
        guard let content = panelContentRect(), let primary = NSScreen.screens.first else { return nil }
        let ours = panel.window.frame
        // Ours in AX coordinates (top left origin).
        let oursTop = primary.frame.maxY - ours.maxY
        let rows = CustomNCPanelController.rowsRect(in: ours, options: options)
        return CGPoint(x: rows.maxX - content.maxX, y: oursTop + (ours.maxY - rows.maxY) - content.minY)
    }

    /// Keep the native window rendering and capture widgets every two seconds.
    func startWidgets() {
        Self.mark("widgets start")
        defer { Self.mark("widgets started") }
        ScreenRecordingPermission.shared.refresh()
        if options.widgets, !ScreenRecordingPermission.shared.isGranted {
            logger.log("Widgets are on, but Screen Recording isn't allowed — leaving them out", level: .warn, tag: "Panel")
        }
        guard showsWidgets, let window else {
            if !widgets.isEmpty { widgets = [] }
            return
        }
        Task { @MainActor [weak self] in
            let (found, size) = await Self.offMain { (Self.widgetFrames(in: window), window.size()) }
            guard let self, self.isActive, let current = self.window, CFEqual(current, window) else { return }
            self.applyWidgets(found)
            guard !self.widgets.isEmpty, let size else { return }
            self.drawWidgets(in: window, size: size)
        }
    }

    /// Runs AX work on the check queue, off the main thread.
    private nonisolated static func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in checkQueue.async { done.resume(returning: work()) } }
    }

    private func drawWidgets(in window: AXUIElement, size: CGSize) {
        guard let target = Self.drawnOffScreen(windowSize: size, screens: Self.axScreens) else {
            logger.log("No place to draw Notification Center's widgets unseen — leaving them out", level: .warn, tag: "Panel")
            return
        }
        desiredOrigin = target
        keepInPlace()
        Self.mark("moved to draw widgets")
        captureWidgets()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.captureWidgets() }
        }
        RunLoop.main.add(timer, forMode: .common)
        widgetTimer = timer
        logger.log("Showing \(widgets.count) widget(s)", tag: "Panel")
    }

    func stopWidgets() {
        widgetTimer?.invalidate()
        widgetTimer = nil
        widgetElements = [:]
    }

    /// Retry when widgets move during capture; the old crop would show the wrong area.
    func captureWidgets(retries: Int = 6) {
        if Self.timing, ProcessInfo.processInfo.systemUptime < widgetCaptureHold {
            FileHandle.standardError.write(Data("[widgets] capture held for \(Int((widgetCaptureHold - ProcessInfo.processInfo.systemUptime) * 1000)) ms more\n".utf8))
        }
        guard isActive, ProcessInfo.processInfo.systemUptime >= widgetCaptureHold,
              let window, let id = PrivateWindowAPI.windowID(for: window) else { return }
        // Widget frames are read off the main thread: Notification Center answers slowly right
        // after opening, and reading them here froze the opening animation.
        let readFrames = { [weak self] () async -> Bool in
            let found = await Self.offMain { Self.widgetFrames(in: window) }
            guard let self, self.isActive, self.showsWidgets, let current = self.window, CFEqual(current, window)
            else { return false }
            self.applyWidgets(found)
            return true
        }
        Task { @MainActor [weak self] in
            guard await readFrames(), let self else { return }
            let rects = Dictionary(self.widgets.map { ($0.id, $0.frameInWindow) }, uniquingKeysWith: { a, _ in a })
            let started = ProcessInfo.processInfo.systemUptime
            let images = await self.widgetCapture.capture(windowID: id, rects: rects)
            if Self.timing {
                let ms = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                FileHandle.standardError.write(Data("[timing] widget capture \(ms) ms, \(images.count) of \(rects.count)\n".utf8))
            }
            guard self.isActive, await readFrames() else { return }
            let settled = self.widgets.allSatisfy { w in
                rects[w.id].map { abs($0.minX - w.frameInWindow.minX) < 1 && abs($0.minY - w.frameInWindow.minY) < 1 } ?? false
            }
            if !settled, Self.timing {
                FileHandle.standardError.write(Data("[widgets] capture dropped: widget moved meanwhile, \(retries) retries left\n".utf8))
            }
            guard settled else {
                if retries > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                        self?.captureWidgets(retries: retries - 1)
                    }
                }
                return
            }
            if images.count < rects.count {
                self.logger.log("Captured \(images.count) of \(rects.count) widget(s)", level: .warn, tag: "Panel")
            }
            Self.mark("widget pictures in (\(images.count))")
            for i in self.widgets.indices {
                if let image = images[self.widgets[i].id] {
                    self.widgets[i].image = image
                    self.widgetImages[self.widgets[i].id] = image
                }
            }
        }
    }

    /// Forward a fractional click to the real widget, temporarily aligning the native panel under
    /// ours.
    /// Restore the pointer and parked window after the click.
    func click(_ widget: NCWidget, at fraction: CGPoint) {
        guard let under = underOurs() else { return }
        let parked = desiredOrigin
        desiredOrigin = under
        keepInPlace(waiting: true)
        let f = widget.frameInWindow
        let point = CGPoint(x: under.x + f.minX + f.width * fraction.x, y: under.y + f.minY + f.height * fraction.y)
        let back = CGEvent(source: nil)?.location
        panel.window.ignoresMouseEvents = true
        router.passThrough = true
        // Wait for the window server to apply positioning and click passthrough.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
                    .post(tap: .cghidEventTap)
            }
            if let back {
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: back, mouseButton: .left)?
                    .post(tap: .cghidEventTap)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self else { return }
                self.router.passThrough = false
                self.panel.window.ignoresMouseEvents = false
            }
            // A widget opening its app closes the panel; one that doesn't goes back.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.isActive, self.desiredOrigin == under else { return }
                self.desiredOrigin = parked
                self.keepInPlace()
            }
        }
        logger.log("Widget clicked: \(widget.appBundleID ?? widget.id)", tag: "Panel")
    }
}
