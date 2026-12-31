import AppKit
@preconcurrency import ApplicationServices

extension NCPanelTakeover {
    /// Refresh within 40 ms of the first event; debouncing to the last event would wait out the
    /// animation.
    func scheduleRefresh() {
        if let pending = pendingRefresh, !pending.isCancelled { return }
        let item = DispatchWorkItem { [weak self] in
            self?.pendingRefresh = nil
            self?.refresh()
        }
        pendingRefresh = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: item)
    }

    /// NN_TIMING=1 reports list read durations.
    nonisolated static let timing = ProcessInfo.processInfo.environment["NN_TIMING"] == "1"

    private struct ListRead {
        /// The list's children that decide the layout, with their elements; nil with no list.
        var entries: [(NCListEntry, AXUIElement)]?
        var editWidgets: AXUIElement?
        var clearMenu: AXUIElement?
        var footer = NCPanelFooter()
        /// The panel's widgets with their frames in the window; nil when not asked for.
        var widgets: NCWidgetRead?
    }

    /// Notification Center's own names and roles a read needs, taken on the main thread.
    struct ReadNames {
        let subroles: Set<String>
        let builtIn: Set<String>
        let hideDetails: Set<String>
        let labFilter: String?
    }

    var readNames: ReadNames {
        ReadNames(subroles: AppNameResolver.bannerSubroles, builtIn: NCActionNames.builtIn,
                  hideDetails: NCActionNames.hideDetails, labFilter: Self.labFilter)
    }

    /// Read AX lists off the main thread so large histories do not delay clicks, typing, or
    /// drawing.
    private static let readQueue = DispatchQueue(label: "com.notificationnanny.panel-read", qos: .userInteractive)

    /// Read synchronously when `now` is true so the opening panel has content before it shows.
    func refresh(now: Bool = false) {
        guard let window else {
            if snapshot != .empty { snapshot = .empty }
            if !widgets.isEmpty { widgets = [] }
            return
        }
        let names = readNames
        // Widgets are read with the list, off the main thread: walking the tree here every event
        // and every watchdog tick made the panel stutter.
        let withWidgets = listReadWidgetLookup(opening: now)
        if now {
            apply(Self.read(window, names, widgets: withWidgets), confirmingDrops: false)
            return
        }
        // Coalesce events during an active read into one additional read.
        guard !reading else { readAgain = true; return }
        reading = true
        let started = ProcessInfo.processInfo.systemUptime
        Self.readQueue.async {
            let result = Self.read(window, names, widgets: withWidgets)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { [weak self] in
                    guard let self else { return }
                    self.reading = false
                    if Self.timing {
                        let ms = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                        FileHandle.standardError.write(Data("[timing] panel read \(ms) ms off the main thread\n".utf8))
                    }
                    if self.isActive, let current = self.window, CFEqual(current, window) { self.apply(result) }
                    if self.readAgain {
                        self.readAgain = false
                        self.refresh()
                    }
                }
            }
        }
    }

    /// Nil leaves widgets out of a list read: while opening with a remembered layout they are
    /// already shown, and their own capture reads them once the panel is up.
    private func listReadWidgetLookup(opening: Bool) -> NCWidgetLookup? {
        guard showsWidgets else { return nil }
        let hasLayout = !widgetCache.layout.isEmpty
        let wanted = opening
            ? NCWidgetWalkPolicy.readsWidgetsWhileOpening(hasLayout: hasLayout)
            : NCWidgetWalkPolicy.listReadIncludesWidgets(hasLayout: hasLayout,
                                                         sinceOpening: ProcessInfo.processInfo.systemUptime - openedAt)
        return wanted ? widgetLookup : nil
    }

    /// How long a loss must last before ours follows it.
    private static let dropConfirm: Double = 0.06

    /// Losses wait for a second read: Notification Center briefly drops rows, or the whole list,
    /// while it rebuilds its tree, and following that blanked ours for a frame.
    private func apply(_ read: ListRead, confirmingDrops: Bool = true) {
        let started = ProcessInfo.processInfo.systemUptime
        defer {
            if Self.timing {
                let ms = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                FileHandle.standardError.write(Data("[timing] panel apply \(ms) ms, \(snapshot.rowCount) rows\n".utf8))
            }
        }
        if showsWidgets {
            if let found = read.widgets { applyWidgetRead(found) }
        } else if !widgets.isEmpty {
            widgets = []
        }
        let entries = read.entries?.map(\.0)
        let next = entries.map(NCPanelSnapshot.build) ?? .empty
        if confirmingDrops, snapshot.drops(in: next) || footer.drops(in: read.footer) {
            if let since = dropSeenAt, started - since >= Self.dropConfirm {
                if Self.timing { FileHandle.standardError.write(Data("[snapshot] loss confirmed\n".utf8)) }
            } else {
                if dropSeenAt == nil {
                    dropSeenAt = started
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.dropConfirm + 0.02) { [weak self] in
                        guard let self, self.isActive else { return }
                        self.refresh()
                    }
                }
                return
            }
        }
        dropSeenAt = nil
        editWidgetsButton = read.editWidgets
        clearMenuButton = read.clearMenu
        if read.footer != footer { footer = read.footer }
        guard let pairs = read.entries, let entries else {
            if snapshot != .empty { snapshot = .empty }
            return
        }
        mapElements(entries: entries, elements: pairs.map(\.1))
        pruneHistoryIfNeeded(next)
        if next != snapshot {
            if Self.timing {
                let rows = next.sections.flatMap(\.groups).flatMap(\.rows).map { "\($0.title):\($0.isStack ? "stack" : "row"):\(Int($0.height))" }
                FileHandle.standardError.write(Data("[snapshot] \(rows) uptime \(ProcessInfo.processInfo.systemUptime)\n".utf8))
            }
            snapshot = next
        }
    }

    private func pruneHistoryIfNeeded(_ value: NCPanelSnapshot) {
        guard pruneOldNotifications() else { return }
        for row in NCHistoryPruning.rowsToClose(in: value) {
            guard let element = rowElements[row.id] else { continue }
            _ = element.performCustomAction(namedAnyOf: NCActionNames.close.union(NCActionNames.clearAll))
        }
    }

    /// Reads the list and footer using AX only; safe off the main thread.
    private nonisolated static func read(_ window: AXUIElement, _ names: ReadNames, widgets: NCWidgetLookup?) -> ListRead {
        var result = ListRead()
        if let widgets { result.widgets = readWidgets(in: window, widgets) }
        // Read the footer separately: an empty panel may have no list, only Edit Widgets.
        if let scroll = find(in: window, depth: 0, { $0.stringAttribute(kAXRoleAttribute as String) == (kAXScrollAreaRole as String) }) {
            let kids = scroll.children()
            result.editWidgets = kids.first { $0.identifier == "widget-editor-button" }
            result.clearMenu = kids.first { $0.stringAttribute(kAXRoleAttribute as String) == "AXMenuButton" && $0.identifier == "xmark" }
            result.footer = NCPanelFooter(editWidgets: result.editWidgets.flatMap { $0.stringAttribute("AXAttributedDescription") },
                                          clear: result.clearMenu.flatMap { $0.stringAttribute(kAXTitleAttribute as String) })
        }
        guard let list = findList(in: window, subroles: names.subroles) else { return result }
        var entries: [(NCListEntry, AXUIElement)] = []
        // In a lab run, a header of an app filtered out goes with its buttons.
        var skippingHeader = false
        for child in visualOrder(list.children()) {
            let role = child.stringAttribute(kAXRoleAttribute as String)
            if skippingHeader, role == (kAXButtonRole as String) { continue }
            skippingHeader = false
            if let sub = child.stringAttribute(kAXSubroleAttribute as String), names.subroles.contains(sub) {
                guard let row = readRow(child, subrole: sub, names) else { continue }
                if let only = names.labFilter, !row.appName.hasPrefix(only) { continue }
                entries.append((.row(row), child))
            } else if role == "AXHeading" {
                let text = cleanAXString(child.stringAttribute("AXAttributedDescription")
                    ?? child.stringAttribute(kAXDescriptionAttribute as String) ?? "")
                if let only = names.labFilter, !text.hasPrefix(only) {
                    skippingHeader = true
                    continue
                }
                entries.append((.heading(text), child))
            } else if role == (kAXButtonRole as String) {
                entries.append((.button, child))
            }
        }
        result.entries = entries
        return result
    }

    /// Map AX elements to the same groups and sections built by NCPanelSnapshot.
    private func mapElements(entries: [NCListEntry], elements: [AXUIElement]) {
        var rows: [String: AXUIElement] = [:]
        var groups: [String: [AXUIElement]] = [:]
        var sections: [Int: AXUIElement] = [:]
        var sectionCount = 1
        var buttonsFor: (group: String?, section: Int?) = (nil, nil)
        for (i, entry) in entries.enumerated() {
            switch entry {
            case .row(let row):
                rows[row.id] = elements[i]
                buttonsFor = (nil, nil)
            case .heading(let text):
                if NCPanelSnapshot.headingOpensGroup(at: i, in: entries) {
                    buttonsFor = ("group:\(sectionCount - 1):\(text)", nil)
                } else {
                    sectionCount += 1
                    buttonsFor = (nil, sectionCount - 1)
                }
            case .button:
                if let g = buttonsFor.group { groups[g, default: []].append(elements[i]) }
                if let s = buttonsFor.section { sections[s] = elements[i] }
            }
        }
        rowElements = rows
        groupButtons = groups
        sectionButtons = sections
    }

    /// Sort by drawn position because AX order can put expanded headers above earlier rows.
    /// Keep header buttons immediately after their heading.
    nonisolated static func visualOrder(_ elements: [AXUIElement]) -> [AXUIElement] {
        let framed = elements.map { ($0, $0.point() ?? .zero) }.sorted { $0.1.y < $1.1.y }
        var lines: [[(AXUIElement, CGPoint)]] = []
        for item in framed {
            if let first = lines.last?.first, abs(item.1.y - first.1.y) < 4 {
                lines[lines.count - 1].append(item)
            } else {
                lines.append([item])
            }
        }
        return lines.flatMap { $0.sorted { $0.1.x < $1.1.x }.map(\.0) }
    }

    private nonisolated static func findList(in el: AXUIElement, subroles: Set<String>, depth: Int = 0) -> AXUIElement? {
        guard depth < 8 else { return nil }
        if el.identifier == "AXNotificationListItems" { return el }
        // Rows sit inside the list; nothing to find below one.
        if let sub = el.stringAttribute(kAXSubroleAttribute as String), subroles.contains(sub) {
            return nil
        }
        for child in el.children() {
            if let found = findList(in: child, subroles: subroles, depth: depth + 1) { return found }
        }
        return nil
    }

    nonisolated static func readRow(_ el: AXUIElement, subrole: String, _ names: ReadNames) -> NCPanelRow? {
        guard let id = el.identifier else { return nil }
        let description = el.stringAttribute("AXAttributedDescription") ?? ""
        let lines = el.identifiedTextValues()
        let appName = AppNameResolver.appName(fromDescription: description, title: lines["title"]) ?? "Notification"
        let field = NotificationActions.replyField(in: el)
        // The time is the one text without an identifier; title, subtitle and body have one.
        let time = el.children().first {
            $0.stringAttribute(kAXRoleAttribute as String) == (kAXStaticTextRole as String) && $0.identifier == nil
        }.flatMap { $0.stringAttribute(kAXValueAttribute as String) }.map(cleanAXString).flatMap { $0.isEmpty ? nil : $0 }
        return NCPanelRow(id: id, appName: appName, title: lines["title"] ?? "", subtitle: lines["subtitle"] ?? "",
                          body: lines["body"] ?? "", isStack: subrole.hasSuffix("Stack"),
                          actions: NotificationActions.appActions(of: el, builtIn: names.builtIn),
                          reply: field.map { $0.stringAttribute(kAXValueAttribute as String) ?? "" },
                          replyPlaceholder: field?.stringAttribute(kAXPlaceholderValueAttribute as String) ?? "",
                          expanded: NotificationActions.isExpanded(el, hideDetails: names.hideDetails),
                          height: el.size()?.height ?? 58, time: time)
    }
}

/// Native footer labels, nil when absent.
struct NCPanelFooter: Equatable {
    var editWidgets: String?
    var clear: String?

    /// A button here is missing from `next`.
    func drops(in next: NCPanelFooter) -> Bool {
        (editWidgets != nil && next.editWidgets == nil) || (clear != nil && next.clear == nil)
    }
}
