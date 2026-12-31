import AppKit
import Combine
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
    var lastShown: NCPanelSnapshot?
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
    /// Last widget layout and pictures, so an opening never waits for a capture. Memory only.
    var widgetCache = NCWidgetCache<NSImage>()
    /// The elements holding the widgets, so a read needn't walk the whole tree.
    var widgetParents: [AXUIElement] = []
    /// When the tree was last walked for widgets (system uptime).
    var lastWidgetWalk: Double?
    var hostSize: CGSize?
    var hostWindowNumber: CGWindowID?
    /// Changes when an opening's widget work ends, so late captures are dropped.
    var widgetSession = 0
    var widgetsDrawn = false
    /// Until the first widget read of an opening, the widgets shown are the remembered ones.
    var widgetsReadThisOpening = false
    /// The widget session whose capture is running.
    var capturingSession: Int?
    var pendingCapture: DispatchWorkItem?
    private var permissionWatch: AnyCancellable?
    var widgetTimer: Timer?
    let actions = NotificationActions()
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
        permissionWatch = ScreenRecordingPermission.shared.$isGranted.sink { [weak self] granted in
            guard !granted else { return }
            MainActor.assumeIsolated { self?.forgetWidgets() }
        }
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
        if !enabled || !next.widgets {
            if isActive, options.widgets {
                stopWidgets()
                if let origin = desiredOrigin, origin.y != Self.parkedY {
                    desiredOrigin = CGPoint(x: origin.x, y: Self.parkedY)
                    keepInPlace()
                }
            }
            forgetWidgets()
        }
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
        // Show the early panel where begin() will put the real one, or it jumps screens on taking over.
        if opening { showEarly(on: preferredScreen() ?? screen) } else if earlyShown { cancelEarly() }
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
            FileHandle.standardError.write(Data("[early] active=\(isActive) shown=\(earlyShown) last=\(lastShown.map { "\($0.rowCount) rows" } ?? "none")\n".utf8))
        }
        guard !isActive, !earlyShown, let last = lastShown else { return }
        options = readOptions()
        snapshot = last
        widgets = cachedWidgets()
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
    func isPanelOpen() -> Bool {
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

    var refreshBurst: [DispatchWorkItem] = []

    let screenFreeze = ScreenFreeze()

    /// When Notification Center last listed no widget while ours had some (system uptime).
    var widgetsMissingSince: Double?

    /// Each widget's menu, by widget ID; see showMenu(for:at:).
    var widgetMenus: [String: [NCMenuItem]] = [:]
    /// Capture deadline in system uptime; resizing widgets need time to finish drawing.
    var widgetCaptureHold: Double = 0
}
