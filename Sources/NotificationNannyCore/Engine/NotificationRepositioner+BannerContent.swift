import AppKit
@preconcurrency import ApplicationServices

extension NotificationRepositioner {
    func overlayContentChanged(for window: AXUIElement) -> Bool {
        let key = CFHash(window)
        guard let shown = overlayContent[key] else { return false }
        guard let current = extractBannerContent(from: findBannerElement(in: window) ?? window,
                                                 knownAppName: appName(for: window)) else { return false }
        return current != shown
    }

    func extractBannerContent(from element: AXUIElement, knownAppName: String?) -> BannerContent? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXAttributedDescription" as CFString, &ref) == .success,
              let val = ref, CFGetTypeID(val) == CFAttributedStringGetTypeID() else { return nil }

        let rawStr = CFAttributedStringGetString((val as! CFAttributedString)) as String
        let str = cleanAXString(rawStr)
        guard !str.isEmpty else { return nil }

        let parsedAppName: String
        let textPart: String
        if let commaRange = str.range(of: ", ") {
            parsedAppName = String(str[str.startIndex..<commaRange.lowerBound])
            textPart = String(str[commaRange.upperBound...])
        } else {
            parsedAppName = knownAppName ?? str
            textPart = str
        }
        var appName = knownAppName ?? parsedAppName

        // Prefer labelled lines for an exact subtitle boundary; older layouts use description
        // heuristics.
        let lines = element.identifiedTextValues()
        var content: BannerContent
        if let title = lines["title"] {
            if knownAppName == nil {
                appName = AppNameResolver.appName(fromDescription: str, title: title) ?? appName
            }
            content = BannerContent(appName: appName, title: title, subtitle: lines["subtitle"] ?? "",
                                    body: lines["body"] ?? "", appIcon: lookupIcon(for: appName))
        } else {
            let (title, body) = splitTitleBody(content: textPart, element: element, appName: appName)
            content = BannerContent(appName: appName, title: title, body: body, appIcon: lookupIcon(for: appName))
        }
        content.actions = NotificationActions.appActions(of: element)
        if !content.actions.isEmpty {
            // A held banner is expanded only to stop it expiring; see holdBanner.
            content.expanded = NotificationActions.isExpanded(element)
                && !heldBanners.contains(element.identifier ?? "")
            if content.expanded, let layout = NotificationActions.expandedButtons(of: element, actions: content.actions) {
                content.shownActions = layout.shown
                content.moreActionsTitle = layout.more
                content.dayView = CalendarDayView.read(NotificationActions.dayViewElements(of: element),
                                                       bannerMinX: element.point()?.x ?? 0, firstButtonTop: layout.top)
            }
            if let field = NotificationActions.replyField(in: element) {
                content.reply = field.stringAttribute(kAXValueAttribute as String) ?? ""
                content.replyPlaceholder = field.stringAttribute(kAXPlaceholderValueAttribute as String) ?? ""
            }
        }
        return content
    }

    private func splitTitleBody(content: String, element: AXUIElement, appName: String) -> (String, String) {
        for text in element.staticTextValues()
        where !text.isEmpty && text.caseInsensitiveCompare(appName) != .orderedSame && content.hasPrefix(text) {
            var body = String(content.dropFirst(text.count))
            if body.hasPrefix(", ") { body.removeFirst(2) }
            body = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return (text, body)
        }
        return Self.heuristicSplit(content)
    }

    private static func heuristicSplit(_ content: String) -> (String, String) {
        let lines = content.components(separatedBy: "\n").filter { !$0.isEmpty }
        if lines.count > 1 {
            return (lines.first ?? content, lines.dropFirst().joined(separator: "\n"))
        }
        let singleLine = lines.first ?? content
        if let lastComma = singleLine.range(of: ", ", options: .backwards) {
            return (String(singleLine[singleLine.startIndex..<lastComma.lowerBound]),
                    String(singleLine[lastComma.upperBound...]))
        }
        return (singleLine, "")
    }

    func lookupIcon(for appName: String) -> NSImage? {
        iconCache.icon(for: appName)
    }
}
