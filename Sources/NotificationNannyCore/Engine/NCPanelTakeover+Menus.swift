import AppKit
@preconcurrency import ApplicationServices

extension NCPanelTakeover {
    /// Mirrors a native row menu at `anchor`; omit app actions already shown as buttons. See
    /// NCMenus.
    func showMenu(for row: NCPanelRow, withAppActions: Bool, at anchor: CGPoint, trailing: Bool) {
        guard let el = rowElements[row.id] else { return }
        let target = NCMenus.target(of: el)
        readRealMenu(of: target) { [weak self] items in
            guard let self, self.isActive, var items else { return }
            if !withAppActions {
                // The buttons come first, then a separator.
                while let first = items.first, first.kind == .action, row.actions.contains(first.title) { items.removeFirst() }
                if items.first?.kind == .separator { items.removeFirst() }
            }
            guard !items.isEmpty else { return }
            self.menu = NCPanelMenu(target: .row(row.id), items: items, anchor: anchor, trailing: trailing)
        }
    }

    /// Show known app actions without reopening the native menu.
    func showOptions(for row: NCPanelRow, at anchor: CGPoint) {
        let items = row.actions.enumerated().map { NCMenuItem(kind: .action, title: $1, occurrence: 0) }
        guard !items.isEmpty else { return }
        menu = NCPanelMenu(target: .options(row.id), items: items, anchor: anchor, trailing: true)
    }

    /// Cache widget menus to avoid exposing the native menu on each open; reopen only to select an
    /// item.
    func showMenu(for widget: NCWidget, at anchor: CGPoint) {
        if let items = widgetMenus[widget.id] {
            menu = NCPanelMenu(target: .widget(widget.id), items: items, anchor: anchor)
            return
        }
        guard let el = widgetElements[widget.id] else { return }
        frozen(for: widget) { [weak self] finished in
            self?.readRealMenu(of: el) { [weak self] items in
                finished()
                guard let self, self.isActive, let items, !items.isEmpty else { return }
                self.widgetMenus[widget.id] = items
                self.menu = NCPanelMenu(target: .widget(widget.id), items: items, anchor: anchor)
            }
        }
    }

    /// Hide the native widget menu behind ScreenFreeze until it closes and the panel is parked
    /// again.
    private func frozen(for widget: NCWidget, _ body: @escaping (@escaping () -> Void) -> Void) {
        let t0 = ProcessInfo.processInfo.systemUptime
        func trace(_ what: String) {
            guard Self.timing else { return }
            FileHandle.standardError.write(Data("[freeze] \(Int((ProcessInfo.processInfo.systemUptime - t0) * 1000)) ms \(what), real window at \(self.window?.point().map { "(\(Int($0.x)),\(Int($0.y)))" } ?? "?")\n".utf8))
        }
        guard let rect = menuArea(for: widget) else { trace("no area"); body {}; return }
        trace("capturing \(Int(rect.rect.minX)),\(Int(rect.rect.minY)) \(Int(rect.rect.width))x\(Int(rect.rect.height))")
        Task { @MainActor [weak self] in
            guard let self else { return }
            let image = await self.screenFreeze.take(rect.rect, on: rect.screen)
            guard self.isActive else { return }
            let shown = image != nil
            if let image {
                // Raise our panel before the freeze image so it never obscures ours.
                self.panel.window.level = ScreenFreeze.panelLevel
                await self.screenFreeze.show(image, over: rect.rect)
            }
            trace("picture \(shown ? "up" : "FAILED"), panel level \(self.panel.window.level.rawValue), body")
            body { [weak self] in
                trace("real menu done")
                guard shown else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                    guard let self else { return }
                    self.screenFreeze.hide()
                    self.panel.window.level = .statusBar
                    trace("picture gone")
                }
            }
        }
    }

    /// Freeze the widget's column across the full screen height, covering the lifted widget and
    /// menu.
    private func menuArea(for widget: NCWidget) -> (rect: NSRect, screen: NSScreen)? {
        guard let window, let origin = window.point() else { return nil }
        let x = origin.x + widget.frameInWindow.midX
        guard let screen = NSScreen.screens.first(where: { x >= $0.frame.minX && x < $0.frame.maxX }) else { return nil }
        let minX = max(screen.frame.minX, origin.x + widget.frameInWindow.minX - 60)
        return (NSRect(x: minX, y: screen.frame.minY, width: screen.frame.maxX - minX, height: screen.frame.height), screen)
    }

    /// Shows the footer menu for clearing banners or all notifications.
    func showClearMenu(at anchor: CGPoint) {
        guard let button = clearMenuButton else { return }
        readRealMenu(of: button) { [weak self] items in
            guard let self, self.isActive, let items, !items.isEmpty else { return }
            self.menu = NCPanelMenu(target: .clear, items: items, anchor: anchor)
        }
    }

    func dismissMenu() { menu = nil }

    /// Route app actions through their reply handling; press other items in the native menu.
    func choose(_ item: NCMenuItem) {
        guard let open = menu else { return }
        menu = nil
        let rowID: String?
        switch open.target {
        case .row(let id), .options(let id): rowID = id
        case .clear, .widget: rowID = nil
        }
        if let rowID, let row = snapshot.sections.lazy.flatMap({ $0.groups }).flatMap({ $0.rows }).first(where: { $0.id == rowID }),
           item.kind == .action, row.actions.contains(item.title) {
            perform(item.title, on: row)
            return
        }
        let element: AXUIElement?
        switch open.target {
        case .row(let id), .options(let id): element = rowElements[id].map(NCMenus.target)
        case .clear: element = clearMenuButton
        case .widget(let id): element = widgetElements[id]
        }
        guard let element else { return }
        if case .widget = open.target {
            widgetCaptureHold = ProcessInfo.processInfo.systemUptime + 0.7
        }
        let pressed: ([NCMenuItem]?) -> Void = { [weak self] items in
            guard let self else { return }
            self.refreshSoon()
            // Refresh the cached menu checkmark and capture the widget after it redraws.
            if case .widget(let id) = open.target {
                if let items { self.widgetMenus[id] = NCMenuItem.choosing(item, in: items) }
                for delay in [0.8, 1.6] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.captureWidgets() }
                }
            }
        }
        if case .widget(let id) = open.target, let widget = widgets.first(where: { $0.id == id }) {
            frozen(for: widget) { [weak self] finished in
                self?.readRealMenu(of: element, press: item) { items in
                    finished()
                    pressed(items)
                }
            }
        } else {
            readRealMenu(of: element, press: item, pressed)
        }
        logger.log("Menu item \(item.title)", tag: "Panel")
    }

    /// Park far off screen while reading menus so the native panel and menu cannot show through
    /// ours.
    private func readRealMenu(of el: AXUIElement, press: NCMenuItem? = nil, _ done: @escaping ([NCMenuItem]?) -> Void) {
        guard let window else { done(nil); return }
        let resting = desiredOrigin.flatMap { $0.y > Self.parkedY + 1 ? $0 : nil }
        if let resting {
            desiredOrigin = CGPoint(x: resting.x, y: Self.parkedY)
            keepInPlace(waiting: true)
        }
        NCMenus.read(of: el, in: window, press: press, logger: logger) { [weak self] items in
            done(items)
            guard let resting else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.isActive, self.desiredOrigin?.y == Self.parkedY else { return }
                self.desiredOrigin = resting
                self.keepInPlace()
                // Recapture after restoring a position where the widget renders.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.captureWidgets() }
            }
        }
    }
}

struct NCPanelMenu: Identifiable, Equatable {
    enum Target: Equatable {
        /// A row's menu button or secondary click.
        case row(String)
        /// A hovered row's Options pill: the app's buttons.
        case options(String)
        /// The footer clear menu.
        case clear
        case widget(String)
    }
    let id = UUID()
    let target: Target
    let items: [NCMenuItem]
    /// Menu anchor in panel coordinates; `trailing` anchors its top right corner.
    let anchor: CGPoint
    var trailing = false
}
