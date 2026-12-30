import AppKit
@preconcurrency import ApplicationServices
import SwiftUI

/// Panel options and banner appearance shared by its rows.
struct NCPanelOptions: Equatable {
    var appFilter = false
    var animation: BannerAnimation = .default
    /// How large it is drawn, 1 being the system's size.
    var scale: CGFloat = 1
    var side: NCPanelSide = .right
    /// How much lower than the system's it starts, in points.
    var topOffset: CGFloat = 0
    /// How far across from its side's place, right being positive.
    var xOffset: CGFloat = 0
    /// Pictures of the real widgets; only acted on with Screen Recording allowed.
    var widgets = false
    /// Cover the native panel with a screen picture while it opens; needs Screen Recording.
    var cover = false
    /// The banners' text colour, nil for the system's.
    var textColor: Color? = nil
    var redact = false
}

/// A widget in Notification Center's panel, as a picture of the real one.
struct NCWidget: Identifiable {
    /// Stable widget identifier from Accessibility.
    let id: String
    /// Where it is in Notification Center's window, in points from the window's top left.
    var frameInWindow: CGRect
    var image: NSImage?

    var appBundleID: String? {
        let parts = id.split(separator: ":")
        return parts.count > 1 ? String(parts[1]) : nil
    }
}

@MainActor
final class NCPanelTakeover: ObservableObject {
    @Published var snapshot: NCPanelSnapshot = .empty
    @Published var options = NCPanelOptions()
    @Published var widgets: [NCWidget] = []
    /// What Notification Center shows under its list.
    @Published var footer = NCPanelFooter()
    var isActive = false

    /// The options as set now; read when the panel opens and when settings change.
    var readOptions: () -> NCPanelOptions = { NCPanelOptions() }
    /// Optional automatic history cleanup; defaults off and retains the 25 newest notifications.
    var pruneOldNotifications: () -> Bool = { false }
    /// Overrides the clicked clock's screen when panel placement follows banners.
    var preferredScreen: () -> NSScreen? = { nil }

    /// Called when the panel opens, before ours shows.
    var onBegin: (() -> Void)?
    /// Called after the panel closes, so the repositioner can place banners again.
    var onEnd: (() -> Void)?
    /// The tint a banner from the app gets, clear for none. Read by the panel's view.
    var tint: (String) -> Color = { _ in .clear }

    @Published var menu: NCPanelMenu?

    let logger: NannyLogger
    let router = PanelClickRouter()
    private lazy var clockShield: ClockOpeningShield = {
        let shield = ClockOpeningShield(logger: logger)
        shield.coverWanted = { [weak self] in self?.readOptions().cover ?? false }
        shield.onReplay = { [weak self] screen, opening in self?.clockWasPressed(on: screen, opening: opening) }
        return shield
    }()
    private var clockSequence = 0
    /// What the panel last showed, for an early opening.
    var lastShown: (snapshot: NCPanelSnapshot, widgets: [NCWidget])?
    var earlyShown = false
    var earlyTimeout: DispatchWorkItem?
    private var clockChecking = false
    var clockScreen: NSScreen?
    lazy var panel = CustomNCPanelController(takeover: self)

    private var ncApp: AXUIElement?
    var window: AXUIElement?
    /// Where Notification Center put its window, given back when the panel closes.
    var home: CGPoint?
    var rowElements: [String: AXUIElement] = [:]
    /// Show Less and Clear of an expanded group, in that order, by group ID.
    var groupButtons: [String: [AXUIElement]] = [:]
    /// Clear All of a section, by section ID.
    var sectionButtons: [Int: AXUIElement] = [:]
    var watchdog: Timer?
    var pendingRefresh: DispatchWorkItem?
    /// Desired native origin: parked, or barely visible for widget capture.
    var desiredOrigin: CGPoint? {
        didSet { updateParkingGuard() }
    }
    var parkingGuard: DispatchSourceTimer?
    var widgetElements: [String: AXUIElement] = [:]
    let widgetCapture = WidgetCapture()
    /// Reuse widget images across openings to avoid empty placeholders during the first capture.
    var widgetImages: [String: NSImage] = [:]
    var widgetTimer: Timer?
    private let actions = NotificationActions()
    /// Mirrors a reply while one is open: the typing goes to Notification Center's field.
    var replyTimer: Timer?
    /// The footer's Edit Widgets and Clear Notifications, while the panel shows them.
    var editWidgetsButton: AXUIElement?
    var clearMenuButton: AXUIElement?
    /// Panel opening time in system uptime.
    var openedAt: Double = 0
    var goingHome: (window: AXUIElement, home: CGPoint, work: DispatchWorkItem)?
    // Delay restoration until the native exit animation ends, or the real panel flashes on screen.
    static let closeAnimation: TimeInterval = 0.8

    /// NN_LAB_PANEL_FILTER limits screenshots to Lab apps so personal notifications stay private.
    static let labFilter = ProcessInfo.processInfo.environment["NN_LAB_PANEL_FILTER"]

    /// Park above every screen in AX coordinates.
    static let parkedY: CGFloat = -9999

    init(logger: NannyLogger) {
        self.logger = logger
    }

    /// Owned windows, including one awaiting restoration, must be left alone by the repositioner.
    func owns(_ window: AXUIElement) -> Bool {
        if isActive, let mine = self.window { return CFEqual(mine, window) }
        if let going = goingHome { return CFEqual(going.window, window) }
        return false
    }

    /// Handles panel events first; returns true when the repositioner has nothing more to do.
    func handle(notification: String, ncApp: AXUIElement, enabled: Bool) -> Bool {
        guard enabled else {
            if isActive { end(reason: "turned off", stillOpen: isPanelOpen()) }
            return false
        }
        self.ncApp = ncApp
        evaluate(trigger: notification)
        guard isActive else { return false }
        // The repositioner still forgets destroyed elements it was tracking.
        return notification != kAXUIElementDestroyedNotification as String
    }

    func settingsChanged(enabled: Bool) {
        if enabled, let ncApp { clockShield.start(app: ncApp) }
        else { stopClockShield() }
        if !enabled, isActive { end(reason: "turned off", stillOpen: isPanelOpen()) }
        let next = readOptions()
        guard next != options else { return }
        options = next
        if isActive { panel.relayout() }
    }

    /// Observe clock input before the first AX panel event, including the first opening.
    func attach(ncApp: AXUIElement, enabled: Bool) {
        self.ncApp = ncApp
        if enabled { clockShield.start(app: ncApp) }
        else { stopClockShield() }
    }

    func stopClockShield() {
        clockSequence += 1
        clockScreen = nil
        clockShield.stop()
    }

    /// Reopening during the native close animation can change AXExpanded without another
    /// layout/focus event. Confirm clock transitions even when AX sends no opening event.
    private func clockWasPressed(on screen: NSScreen, opening: Bool) {
        if opening { showEarly(on: screen) } else if earlyShown { cancelEarly() }
        clockSequence += 1
        let sequence = clockSequence
        clockScreen = screen
        for delay in [0.05, 0.15, 0.3, 0.5, 0.8, 1.2, 1.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.clockSequence == sequence, !self.clockChecking, let app = self.ncApp else { return }
                self.clockChecking = true
                Self.checkQueue.async { [weak self] in
                    let open = Self.isPanelOpen(app)
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.clockChecking = false
                        guard self.clockSequence == sequence else { return }
                        if Self.timing {
                            FileHandle.standardError.write(Data("[clock check] \(sequence) after \(delay)s open=\(open) active=\(self.isActive)\n".utf8))
                        }
                        if open, !self.isActive { self.begin() }
                    }
                }
            }
        }
    }

    /// The forwarded click opens Notification Center; ours needn't wait for AX to say so.
    /// The normal opening takes over the shown panel; without one it goes away again.
    private func showEarly(on screen: NSScreen) {
        if Self.timing {
            FileHandle.standardError.write(Data("[early] active=\(isActive) shown=\(earlyShown) last=\(lastShown.map { "\($0.snapshot.rowCount) rows" } ?? "none")\n".utf8))
        }
        guard !isActive, !earlyShown, let last = lastShown else { return }
        options = readOptions()
        snapshot = last.snapshot
        widgets = last.widgets
        earlyShown = true
        panel.show(on: screen)
        Self.mark("early panel shown")
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.earlyShown, !self.isActive else { return }
            self.logger.log("Notification Center didn't open after the clock click — hiding the early panel",
                            level: .warn, tag: "Panel")
            self.cancelEarly()
        }
        earlyTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: timeout)
    }

    private func cancelEarly() {
        earlyTimeout?.cancel()
        earlyTimeout = nil
        earlyShown = false
        guard !isActive else { return }
        panel.hide(after: options.animation.outroDuration)
        DispatchQueue.main.asyncAfter(deadline: .now() + options.animation.outroDuration + 0.1) { [weak self] in
            guard let self, !self.isActive, !self.earlyShown else { return }
            self.snapshot = .empty
            self.widgets = []
        }
    }

    func evaluate(trigger: String) {
        guard isActive else {
            if isPanelOpen() { begin() }
            return
        }
        keepInPlace()
        check(trigger: trigger)
    }

    /// While ours is up, asks Notification Center off the main thread: it answers slowly while
    /// its own panel animates, and asking from here froze our opening animation halfway.
    nonisolated static let checkQueue = DispatchQueue(label: "com.notificationnanny.panel-check", qos: .userInteractive)
    private var checking = false
    var checkAgain: String?

    private func check(trigger: String) {
        guard !checking else { checkAgain = trigger; return }
        guard let ncApp, let window else { return }
        checking = true
        let sequence = clockSequence
        Self.checkQueue.async {
            let open = Self.panelOpenState(ncApp)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { [weak self] in
                    guard let self else { return }
                    self.checking = false
                    if let open, self.clockSequence == sequence, self.isActive,
                       let current = self.window, CFEqual(current, window) {
                        if open { self.scheduleRefresh() } else { self.end(reason: "closed, seen on \(trigger)") }
                    }
                    if let again = self.checkAgain {
                        self.checkAgain = nil
                        if self.isActive { self.check(trigger: again) }
                    }
                }
            }
        }
    }

    /// Take over only when Notification Center reports AXExpanded.
    private func isPanelOpen() -> Bool {
        guard let ncApp else { return false }
        return Self.isPanelOpen(ncApp)
    }

    nonisolated static func isPanelOpen(_ ncApp: AXUIElement) -> Bool {
        panelOpenState(ncApp) ?? false
    }

    /// An AX timeout says nothing about whether the panel closed.
    private nonisolated static func panelOpenState(_ ncApp: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ncApp, "AXExpanded" as CFString, &value) == .success else { return nil }
        return value as? Bool
    }

    func hostWindow() -> AXUIElement? {
        guard let ncApp else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ncApp, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        // Only park fullscreen hosts; desktop widgets have separate windows owned by the same
        // process.
        return windows.filter { $0.stringAttribute(kAXSubroleAttribute as String) == "AXSystemDialog" }
            .max { ($0.size()?.width ?? 0) < ($1.size()?.width ?? 0) }
    }

    /// NN_TIMING=1: logs main thread gaps over 50 ms in the first two seconds after opening.
    var stallTimer: Timer?

    var reading = false
    var readAgain = false

    /// When a read first lost rows or footer buttons that ours still shows (system uptime).
    var dropSeenAt: Double?

    // MARK: Actions, passed back to Notification Center

    var refreshBurst: [DispatchWorkItem] = []

    /// Repeat reads after actions because AX may finish updating without another event.
    private func refreshSoon() {
        refreshBurst.forEach { $0.cancel() }
        refreshBurst = [0.05, 0.2, 0.45, 0.9].map { delay in
            let item = DispatchWorkItem { [weak self] in self?.refresh() }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return item
        }
    }

    /// What a click on the row does in Notification Center: opens the notification, or
    /// expands a collapsed stack.
    func activate(_ row: NCPanelRow) {
        menu = nil
        guard let el = rowElements[row.id] else { return }
        if !row.isStack, let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == row.appName }) {
            app.activate()
        }
        let pressed = AXUIElementPerformAction(el, kAXPressAction as CFString)
        let sinceOpen = Int((ProcessInfo.processInfo.systemUptime - openedAt) * 1000)
        logger.log("Row pressed \(sinceOpen) ms after opening: \(pressed.rawValue), \(rowElements.count) rows known", tag: "Panel")
        guard !row.isStack else {
            refreshSoon()
            // An open reply consumes the first press; only then retry expansion to avoid toggling
            // an expanding stack shut.
            let replyOpen = snapshot.sections.contains { $0.groups.contains { $0.rows.contains { $0.reply != nil } } }
            guard replyOpen else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.isActive, let el = self.rowElements[row.id],
                      el.stringAttribute(kAXSubroleAttribute as String)?.hasSuffix("Stack") == true else { return }
                AXUIElementPerformAction(el, kAXPressAction as CFString)
                self.refreshSoon()
            }
            return
        }
        // Explicitly close the parked panel after opening a notification because it receives no
        // outside click.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.isActive, self.isPanelOpen() else { return }
            if !Self.pressMenuBarClock() {
                self.logger.log("Couldn't find the menu bar clock to close Notification Center", level: .warn, tag: "Panel")
            }
        }
    }

    /// Presses the clock found by hit testing; on macOS 27 it belongs to MenuBarAgent.
    @discardableResult
    static func pressMenuBarClock() -> Bool {
        guard let screen = NSScreen.screens.first else { return false }
        let system = AXUIElementCreateSystemWide()
        let right = Int(screen.frame.maxX)
        for x in stride(from: right - 1, through: right - 500, by: -6) {
            var el: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(x), 12, &el) == .success, let el,
                  el.identifier == "com.apple.menuextra.clock" else { continue }
            return AXUIElementPerformAction(el, kAXPressAction as CFString) == .success
        }
        return false
    }

    /// Performs an app action; replies focus the native field and mirror its text in ours.
    func perform(_ action: String, on row: NCPanelRow) {
        menu = nil
        guard let el = rowElements[row.id] else { return }
        let performed = actions.perform(action, id: row.id, on: el) { [weak self] opensReply in
            guard let self else { return }
            self.refreshSoon()
            if opensReply { self.mirrorReplies() }
        }
        logger.log(performed ? "Action \(action) on \(row.appName)"
                   : "Action \(action) on \(row.appName) not offered; it offers \(NotificationActions.appActions(of: el))",
                   level: performed ? .info : .warn, tag: "Panel")
    }

    /// Toggle the native row's action buttons.
    func toggleDetails(_ row: NCPanelRow) {
        menu = nil
        guard let el = rowElements[row.id] else { return }
        actions.toggleDetails(of: el)
        refreshSoon()
    }

    func sendReply(_ row: NCPanelRow) {
        guard let el = rowElements[row.id] else { return }
        actions.send(id: row.id, on: el)
        refreshSoon()
    }

    /// Poll only replying rows at 10 Hz; rereading the full list stalls the main thread.
    private func mirrorReplies() {
        guard replyTimer == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let replying = self.snapshot.sections.flatMap(\.groups).flatMap(\.rows).filter { $0.reply != nil }
                guard !replying.isEmpty else {
                    self.replyTimer?.invalidate()
                    self.replyTimer = nil
                    self.refresh()
                    return
                }
                for row in replying { self.refreshRow(row.id) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        replyTimer = timer
    }

    /// Reads one row again and puts it in place, the rest of the list as it was.
    private func refreshRow(_ id: String) {
        guard let el = rowElements[id], let sub = el.stringAttribute(kAXSubroleAttribute as String),
              let fresh = Self.readRow(el, subrole: sub, readNames) else { return }
        var next = snapshot
        for s in next.sections.indices {
            for g in next.sections[s].groups.indices {
                if let r = next.sections[s].groups[g].rows.firstIndex(where: { $0.id == id }) {
                    next.sections[s].groups[g].rows[r] = fresh
                }
            }
        }
        if next != snapshot { snapshot = next }
    }

    /// Close one notification, or Clear All for a collapsed stack.
    func close(_ row: NCPanelRow) {
        menu = nil
        guard let el = rowElements[row.id] else { return }
        let done = el.performCustomAction(namedAnyOf: row.isStack ? NCActionNames.clearAll : NCActionNames.close)
            || el.performCustomAction(namedAnyOf: NCActionNames.close.union(NCActionNames.clearAll))
        if !done { logger.log("Notification has no Close action", level: .warn, tag: "Panel") }
        refreshSoon()
    }

    func collapse(_ group: NCPanelSnapshot.Group) {
        menu = nil
        guard let showLess = groupButtons[group.id]?.first else { return }
        AXUIElementPerformAction(showLess, kAXPressAction as CFString)
        refreshSoon()
    }

    func clear(_ group: NCPanelSnapshot.Group) {
        menu = nil
        if group.expanded, let clear = groupButtons[group.id]?.last {
            AXUIElementPerformAction(clear, kAXPressAction as CFString)
        } else {
            for row in group.rows { close(row) }
        }
        refreshSoon()
    }

    func clearAll(_ section: NCPanelSnapshot.Section) {
        menu = nil
        if let button = sectionButtons[section.id] {
            AXUIElementPerformAction(button, kAXPressAction as CFString)
        } else {
            for group in section.groups { clear(group) }
        }
        refreshSoon()
    }

    func editWidgets() {
        menu = nil
        guard let button = editWidgetsButton else { return }
        AXUIElementPerformAction(button, kAXPressAction as CFString)
        refreshSoon()
    }

    // MARK: Notification Center's menus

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

    private let screenFreeze = ScreenFreeze()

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

    /// When Notification Center last listed no widget while ours had some (system uptime).
    var widgetsMissingSince: Double?

    /// Each widget's menu, by widget ID; see showMenu(for:at:).
    private var widgetMenus: [String: [NCMenuItem]] = [:]
    /// Capture deadline in system uptime; resizing widgets need time to finish drawing.
    var widgetCaptureHold: Double = 0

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
