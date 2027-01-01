@preconcurrency import ApplicationServices
import AppKit

/// Forwards app actions to native notifications and mirrors native reply fields.
/// AX actions reach the notifying app even while the native host is parked.
@MainActor
final class NotificationActions {
    /// Actions offered before opening a reply; the newly offered action sends it.
    private var offeredBefore: [String: [String]] = [:]
    /// Watches for an app the last action launches; see bringForwardLaunches.
    private var launchWatch: NSObjectProtocol?

    /// The app's own actions on the notification, in Notification Center's order.
    static func appActions(of el: AXUIElement) -> [String] {
        appActions(of: el, builtIn: NCActionNames.builtIn)
    }

    /// Accepts native built in names explicitly for reads off the main thread.
    nonisolated static func appActions(of el: AXUIElement, builtIn: Set<String>) -> [String] {
        var ref: CFArray?
        guard AXUIElementCopyActionNames(el, &ref) == .success, let actions = ref as? [String] else { return [] }
        return actions.filter { $0.hasPrefix("Name:") }.map(customActionName)
            .filter { !builtIn.contains($0) }
    }

    /// The buttons an expanded banner shows itself, top to bottom, and the title of the menu
    /// button under them that holds the rest ("More Actions…"), and where the first one starts;
    /// nil when it shows none.
    nonisolated static func expandedButtons(of el: AXUIElement, actions: [String])
        -> (shown: [String], more: String?, top: CGFloat)? {
        let names = Set(actions)
        var buttons: [(name: String, y: CGFloat)] = []
        var menus: [(name: String, y: CGFloat)] = []
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard depth < 4 else { return }
            let role = e.stringAttribute(kAXRoleAttribute as String)
            let title = e.stringAttribute(kAXTitleAttribute as String) ?? e.stringAttribute(kAXDescriptionAttribute as String) ?? ""
            let y = e.point()?.y ?? 0
            if role == (kAXButtonRole as String), names.contains(title) { buttons.append((title, y)) }
            if role == (kAXMenuButtonRole as String), !title.isEmpty { menus.append((title, y)) }
            for child in e.children() { walk(child, depth + 1) }
        }
        walk(el, 0)
        guard let top = buttons.map(\.y).min() else { return nil }
        // The header has a menu button of its own; the one meant here sits under the buttons.
        let more = menus.filter { $0.y > top }.max { $0.y < $1.y }?.name
        return (buttons.sorted { $0.y < $1.y }.map(\.name), more, top)
    }

    /// The texts and images an expanded banner shows, for CalendarDayView.
    nonisolated static func dayViewElements(of el: AXUIElement) -> [CalendarDayView.Element] {
        var found: [CalendarDayView.Element] = []
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard depth < 4 else { return }
            let role = e.stringAttribute(kAXRoleAttribute as String)
            if role == (kAXStaticTextRole as String) || role == (kAXImageRole as String),
               let origin = e.point(), let size = e.size() {
                var names: CFArray?
                AXUIElementCopyActionNames(e, &names)
                let text = e.stringAttribute(kAXValueAttribute as String) ?? e.stringAttribute(kAXTitleAttribute as String) ?? ""
                found.append(.init(isImage: role == (kAXImageRole as String), text: cleanAXString(text),
                                   frame: CGRect(origin: origin, size: size),
                                   hasActions: ((names as? [String]) ?? []).isEmpty == false))
            }
            for child in e.children() { walk(child, depth + 1) }
        }
        for child in el.children() { walk(child, 1) }
        return found
    }

    /// Hide Details is offered only while the native action buttons are expanded.
    static func isExpanded(_ el: AXUIElement) -> Bool {
        isExpanded(el, hideDetails: NCActionNames.hideDetails)
    }

    nonisolated static func isExpanded(_ el: AXUIElement, hideDetails: Set<String>) -> Bool {
        var ref: CFArray?
        guard AXUIElementCopyActionNames(el, &ref) == .success, let actions = ref as? [String] else { return false }
        return actions.contains { hideDetails.contains(customActionName($0)) }
    }

    /// The reply field Notification Center shows in the notification, if one is open.
    nonisolated static func replyField(in el: AXUIElement, depth: Int = 0) -> AXUIElement? {
        guard depth < 6 else { return nil }
        if let role = el.stringAttribute(kAXRoleAttribute as String),
           role == (kAXTextAreaRole as String) || role == (kAXTextFieldRole as String) { return el }
        for child in el.children() {
            if let found = replyField(in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    func toggleDetails(of el: AXUIElement) {
        let names = Self.isExpanded(el) ? NCActionNames.hideDetails : NCActionNames.showDetails
        el.performCustomAction(namedAnyOf: names)
    }

    /// A button inside the notification with this title, for apps that draw their buttons as
    /// elements rather than offering them as actions.
    nonisolated static func button(named name: String, in el: AXUIElement, depth: Int = 0) -> AXUIElement? {
        guard depth < 6 else { return nil }
        if el.stringAttribute(kAXRoleAttribute as String) == (kAXButtonRole as String),
           [kAXTitleAttribute, kAXDescriptionAttribute].contains(where: { el.stringAttribute($0 as String) == name }) {
            return el
        }
        for child in el.children() {
            if let found = button(named: name, in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    /// Perform an app action, focus any reply field, and report whether it opened to `then`.
    /// Returns false, without calling `then`, when the notification has no such action or button.
    @discardableResult
    func perform(_ name: String, id: String, on el: AXUIElement,
                 then: @escaping (_ opensReply: Bool) -> Void) -> Bool {
        offeredBefore[id] = Self.appActions(of: el)
        let performed = el.performCustomAction(namedAnyOf: [name])
            || Self.button(named: name, in: el).map { AXUIElementPerformAction($0, kAXPressAction as CFString) == .success } == true
        guard performed else {
            offeredBefore[id] = nil
            return false
        }
        bringForwardLaunches(for: 3)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            // Only a reply needs the actions from before it, to find its send action.
            guard let field = Self.replyField(in: el) else {
                self?.offeredBefore[id] = nil
                then(false)
                return
            }
            // A reply keeps the frontmost app frontmost.
            self?.stopLaunchWatch()
            AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            then(true)
        }
        return true
    }

    /// An app an action launches, like the meeting app a calendar's Join opens, can start
    /// behind the frontmost one: the click was on our banner, so Notification Center has none
    /// to hand the focus on with. Bring forward any app launching shortly after.
    private func bringForwardLaunches(for seconds: Double) {
        stopLaunchWatch()
        let watch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular else { return }
            app.activate()
            // The first launch is the one the action started; an unrelated one after it must not
            // take the focus from what is being typed.
            MainActor.assumeIsolated { self?.stopLaunchWatch() }
        }
        launchWatch = watch
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if let self, self.launchWatch === watch { self.stopLaunchWatch() }
        }
    }

    private func stopLaunchWatch() {
        if let launchWatch { NSWorkspace.shared.notificationCenter.removeObserver(launchWatch) }
        launchWatch = nil
    }

    /// Finds the new action offered after a reply opens; falls back to the last app action if
    /// unknown.
    func sendAction(id: String, on el: AXUIElement) -> String? {
        let now = Self.appActions(of: el)
        if let before = offeredBefore[id], let new = now.first(where: { !before.contains($0) }) { return new }
        return now.last
    }

    func send(id: String, on el: AXUIElement) {
        guard let name = sendAction(id: id, on: el) else { return }
        el.performCustomAction(namedAnyOf: [name])
        offeredBefore[id] = nil
    }

    func forget(_ id: String) { offeredBefore[id] = nil }

    func forgetAll() { offeredBefore.removeAll() }
}
