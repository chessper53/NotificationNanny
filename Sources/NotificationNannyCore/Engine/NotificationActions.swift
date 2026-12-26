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
        guard performed else { return false }
        bringForwardLaunches(for: 3)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let field = Self.replyField(in: el) else { then(false); return }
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
        ) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular else { return }
            app.activate()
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
}
