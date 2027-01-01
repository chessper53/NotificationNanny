import AppKit
@preconcurrency import ApplicationServices

extension NCPanelTakeover {
    /// Repeat reads after actions because AX may finish updating without another event.
    func refreshSoon() {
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
        let opening = openedAt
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
        // Only after a press that worked, and only the panel that was clicked: one reopened in the
        // meantime is a new opening and must stay.
        guard pressed == .success else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.isActive, self.openedAt == opening, self.isPanelOpen() else { return }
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
        // Notification Center's own button clears the whole section; with the app filter on, only
        // the groups shown may go.
        let full = snapshot.sections.first { $0.id == section.id }
        if Self.showsWholeSection(section, of: full), let button = sectionButtons[section.id] {
            AXUIElementPerformAction(button, kAXPressAction as CFString)
        } else {
            for group in section.groups { clear(group) }
        }
        refreshSoon()
    }

    /// Whether `shown` is all of the section as Notification Center has it.
    nonisolated static func showsWholeSection(_ shown: NCPanelSnapshot.Section, of full: NCPanelSnapshot.Section?) -> Bool {
        guard let full else { return false }
        return Set(shown.groups.map(\.id)) == Set(full.groups.map(\.id))
    }

    func editWidgets() {
        menu = nil
        guard let button = editWidgetsButton else { return }
        AXUIElementPerformAction(button, kAXPressAction as CFString)
        refreshSoon()
    }
}
