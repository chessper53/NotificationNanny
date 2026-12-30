import AppKit
@preconcurrency import ApplicationServices

/// What an AX read for widgets is told: the known widgets' parents and whether to walk the tree.
struct NCWidgetLookup: @unchecked Sendable {
    let parents: [AXUIElement]
    let known: [String]
    let fullWalk: Bool
}

/// Widgets found by an AX read, with their frames in Notification Center's window.
struct NCWidgetRead: @unchecked Sendable {
    var found: [(String, AXUIElement, CGRect)] = []
    /// The widgets' parents after a full walk; nil when the quick read held.
    var parents: [AXUIElement]?
    var windowSize: CGSize?
}

extension NCPanelTakeover {
    var showsWidgets: Bool {
        options.widgets && ScreenRecordingPermission.shared.isGranted
    }

    nonisolated static let widgetPrefix = "widget-local:"

    /// The next widget read: a quick one through the known parents unless a full walk is due.
    var widgetLookup: NCWidgetLookup {
        // Widgets a walk lost are not known, even while ours still shows them.
        let known = widgetParents.isEmpty ? [] : widgetCache.layout.map(\.id)
        return NCWidgetLookup(parents: widgetParents, known: known,
                              fullWalk: NCWidgetWalkPolicy.needsFullWalk(known: known, lastFullWalk: lastWidgetWalk,
                                                                         now: ProcessInfo.processInfo.systemUptime))
    }

    /// AX only, safe off the main thread. Asks the known parents first and walks the whole tree
    /// only when that finds anything other than the known widgets.
    nonisolated static func readWidgets(in window: AXUIElement, _ lookup: NCWidgetLookup) -> NCWidgetRead {
        guard let origin = window.point() else { return NCWidgetRead() }
        let size = window.size()
        if !lookup.fullWalk {
            // The last walk found no widgets and the next isn't due yet.
            guard !lookup.parents.isEmpty else { return NCWidgetRead(found: [], parents: nil, windowSize: size) }
            var quick: [(String, AXUIElement)] = []
            for parent in lookup.parents {
                for child in parent.children() {
                    if let id = child.identifier, id.hasPrefix(widgetPrefix) { quick.append((id, child)) }
                }
            }
            if NCWidgetWalkPolicy.quickReadHolds(known: lookup.known, found: quick.map(\.0)) {
                return NCWidgetRead(found: framed(quick, origin: origin), parents: nil, windowSize: size)
            }
            if timing { FileHandle.standardError.write(Data("[widgets] quick read missed, walking the tree\n".utf8)) }
        }
        var found: [(String, AXUIElement)] = []
        var parents: [AXUIElement] = []
        collectWidgets(in: window, parent: nil, into: &found, parents: &parents)
        return NCWidgetRead(found: framed(found, origin: origin), parents: parents, windowSize: size)
    }

    private nonisolated static func framed(_ found: [(String, AXUIElement)],
                                           origin: CGPoint) -> [(String, AXUIElement, CGRect)] {
        found.compactMap { id, el in
            guard let p = el.point(), let size = el.size() else { return nil }
            return (id, el, CGRect(x: p.x - origin.x, y: p.y - origin.y, width: size.width, height: size.height))
        }
    }

    func applyWidgetRead(_ read: NCWidgetRead) {
        if let parents = read.parents {
            widgetParents = parents
            lastWidgetWalk = ProcessInfo.processInfo.systemUptime
        }
        if let size = read.windowSize { hostSize = size }
        applyWidgets(read.found)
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
            let shown = previous[id]?.image.flatMap {
                NCWidgetCapturePolicy.keepsShownPicture(pictureSize: $0.size, newSize: frame.size,
                                                        restored: !widgetsReadThisOpening) ? $0 : nil
            }
            next.append(NCWidget(id: id, frameInWindow: frame,
                                 image: shown ?? widgetCache.picture(for: id, size: frame.size)))
            elements[id] = el
            // Delay capture while a resized widget redraws.
            if let before = previous[id]?.frameInWindow.size, before != frame.size {
                widgetCaptureHold = max(widgetCaptureHold, now + 0.9)
            }
        }
        widgetElements = elements
        widgetsReadThisOpening = true
        widgetCache.remember(next.map { NCWidgetSlot(id: $0.id, frame: $0.frameInWindow) })
        if next.map(\.id) != widgets.map(\.id) || next.map(\.frameInWindow) != widgets.map(\.frameInWindow) {
            widgets = next
        }
    }

    /// The remembered widgets with their last good pictures, for an opening that must not wait.
    func cachedWidgets() -> [NCWidget] {
        guard options.widgets, !widgetCache.layout.isEmpty else { return [] }
        // A revoked permission must not show pictures taken while it was allowed.
        ScreenRecordingPermission.shared.refresh()
        guard showsWidgets else { return [] }
        return widgetCache.layout.map {
            NCWidget(id: $0.id, frameInWindow: $0.frame, image: widgetCache.picture(for: $0.id, size: $0.frame.size))
        }
    }

    /// Drops every remembered picture and layout: widgets turned off or Screen Recording revoked.
    func forgetWidgets() {
        if !widgetCache.isEmpty, Self.timing {
            FileHandle.standardError.write(Data("[widgets] forgot \(widgetCache.pictureCount) picture(s)\n".utf8))
        }
        widgetCache.clear()
        widgetParents = []
        lastWidgetWalk = nil
        if !widgets.isEmpty { widgets = [] }
    }

    /// Collect panel widgets only; desktop widgets live in separate windows.
    private nonisolated static func collectWidgets(in el: AXUIElement, parent: AXUIElement?,
                                                   into found: inout [(String, AXUIElement)],
                                                   parents: inout [AXUIElement], depth: Int = 0) {
        guard depth < 10 else { return }
        if let id = el.identifier, id.hasPrefix(widgetPrefix) {
            found.append((id, el))
            if let parent, !parents.contains(where: { CFEqual($0, parent) }) { parents.append(parent) }
            return
        }
        if el.identifier == "AXNotificationListItems" { return }
        for child in el.children() {
            collectWidgets(in: child, parent: el, into: &found, parents: &parents, depth: depth + 1)
        }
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

    /// Capture widgets after the panel is visible and every two seconds while it is up. The panel
    /// already shows the remembered pictures, so nothing here holds up the opening.
    func startWidgets() {
        Self.mark("widgets start")
        defer { Self.mark("widgets started") }
        ScreenRecordingPermission.shared.refresh()
        if options.widgets, !ScreenRecordingPermission.shared.isGranted {
            logger.log("Widgets are on, but Screen Recording isn't allowed — leaving them out", level: .warn, tag: "Panel")
        }
        guard showsWidgets, window != nil else {
            if !widgets.isEmpty { widgets = [] }
            return
        }
        let pictured = !widgets.isEmpty && widgets.allSatisfy { $0.image != nil }
        scheduleCapture(after: NCWidgetCapturePolicy.firstCaptureDelay(allPictured: pictured))
        let timer = Timer(timeInterval: NCWidgetCapturePolicy.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.captureWidgets() }
        }
        RunLoop.main.add(timer, forMode: .common)
        widgetTimer = timer
    }

    /// Runs AX work on the check queue, off the main thread.
    nonisolated static func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in checkQueue.async { done.resume(returning: work()) } }
    }

    private func scheduleCapture(after delay: Double, attempt: Int = 0) {
        pendingCapture?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingCapture = nil
            self?.captureWidgets(attempt: attempt)
        }
        pendingCapture = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Move the native window where it is drawn but unseen, once per opening; widgets render only
    /// while part of it is on a screen.
    private func drawForCapture() -> Bool {
        if widgetsDrawn { return true }
        // A click or a menu read has the window elsewhere for now.
        guard desiredOrigin?.y == Self.parkedY else { return true }
        guard let size = hostSize, let target = Self.drawnOffScreen(windowSize: size, screens: Self.axScreens) else {
            logger.log("No place to draw Notification Center's widgets unseen — leaving them out", level: .warn, tag: "Panel")
            return false
        }
        desiredOrigin = target
        keepInPlace()
        widgetsDrawn = true
        Self.mark("moved to draw widgets")
        logger.log("Showing \(widgets.count) widget(s)", tag: "Panel")
        return true
    }

    func stopWidgets() {
        widgetTimer?.invalidate()
        widgetTimer = nil
        pendingCapture?.cancel()
        pendingCapture = nil
        widgetElements = [:]
        widgetsDrawn = false
        widgetsReadThisOpening = false
        widgetsMissingSince = nil
        hostWindowNumber = nil
        widgetSession += 1
    }

    private func isCurrent(_ session: Int, _ window: AXUIElement) -> Bool {
        guard isActive, showsWidgets, widgetSession == session, let current = self.window else { return false }
        return CFEqual(current, window)
    }

    /// Takes new pictures and swaps in only those that are not blank and whose widget stayed put;
    /// the rest keep what they show and are tried again shortly.
    func captureWidgets(attempt: Int = 0) {
        guard isActive, showsWidgets, let window else { return }
        let wait = NCWidgetCapturePolicy.delay(now: ProcessInfo.processInfo.systemUptime, heldUntil: widgetCaptureHold)
        if wait > 0 {
            if Self.timing {
                FileHandle.standardError.write(Data("[widgets] capture held for \(Int(wait * 1000)) ms more\n".utf8))
            }
            scheduleCapture(after: wait, attempt: attempt)
            return
        }
        let session = widgetSession
        guard NCWidgetCapturePolicy.mayStartCapture(running: capturingSession, session: session) else { return }
        capturingSession = session
        let lookup = widgetLookup
        Task { @MainActor [weak self] in
            // Widget frames are read off the main thread: Notification Center answers slowly right
            // after opening, and reading them here froze the opening animation.
            let before = await Self.offMain { Self.readWidgets(in: window, lookup) }
            guard let self else { return }
            defer { if self.capturingSession == session { self.capturingSession = nil } }
            guard self.isCurrent(session, window) else { return }
            self.applyWidgetRead(before)
            if self.widgets.isEmpty {
                // Right after opening, Notification Center may not list its widgets yet.
                if let delay = NCWidgetCapturePolicy.retryDelay(attempt: attempt) {
                    self.scheduleCapture(after: delay, attempt: attempt + 1)
                }
                return
            }
            guard self.drawForCapture(), let id = self.hostWindowID(window) else { return }
            let rects = Dictionary(self.widgets.map { ($0.id, $0.frameInWindow) }, uniquingKeysWith: { a, _ in a })
            let started = ProcessInfo.processInfo.systemUptime
            let images = await self.widgetCapture.capture(windowID: id, rects: rects)
            if Self.timing {
                let ms = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                FileHandle.standardError.write(Data("[timing] widget capture \(ms) ms, \(images.count) of \(rects.count), attempt \(attempt)\n".utf8))
            }
            guard self.isCurrent(session, window) else { return }
            let again = self.widgetLookup
            let after = await Self.offMain { Self.readWidgets(in: window, again) }
            guard self.isCurrent(session, window) else { return }
            self.applyWidgetRead(after)
            let frames = Dictionary(self.widgets.map { ($0.id, $0.frameInWindow) }, uniquingKeysWith: { a, _ in a })
            let verdict = NCWidgetCapturePolicy.judge(captured: rects, pictured: Set(images.keys), framesNow: frames)
            if !verdict.accepted.isEmpty {
                var next = self.widgets
                for i in next.indices where verdict.accepted.contains(next[i].id) {
                    guard let image = images[next[i].id], let rect = rects[next[i].id] else { continue }
                    next[i].image = image
                    self.widgetCache.store(image, for: next[i].id, size: rect.size)
                }
                self.widgets = next
                Self.mark("widget pictures in (\(verdict.accepted.count))")
            }
            guard verdict.retry else { return }
            if let delay = NCWidgetCapturePolicy.retryDelay(attempt: attempt) {
                if Self.timing {
                    FileHandle.standardError.write(Data("[widgets] \(frames.count - verdict.accepted.count) blank or moved, retry in \(Int(delay * 1000)) ms\n".utf8))
                }
                self.scheduleCapture(after: delay, attempt: attempt + 1)
            } else {
                self.logger.log("Captured \(verdict.accepted.count) of \(frames.count) widget(s)", level: .warn, tag: "Panel")
            }
        }
    }

    /// The window server's ID for the host, asked once per opening.
    private func hostWindowID(_ window: AXUIElement) -> CGWindowID? {
        if let known = hostWindowNumber { return known }
        hostWindowNumber = PrivateWindowAPI.windowID(for: window)
        return hostWindowNumber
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
