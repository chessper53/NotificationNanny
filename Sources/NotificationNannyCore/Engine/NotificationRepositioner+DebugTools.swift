import AppKit
@preconcurrency import ApplicationServices

extension NotificationRepositioner {
    /// The group a window is placed by while it shows a test: bound by the first look at its
    /// banner, so a later banner sharing the window doesn't change it.
    func effectiveTestGroup(for window: AXUIElement) -> UUID?? {
        guard !activeTests.isEmpty else { return nil }
        let key = CFHash(window)
        if let bound = testWindows[key] {
            if let test = activeTests.test(titled: bound.title) { return .some(test.group) }
            testWindows.removeValue(forKey: key)
        }
        guard let test = activeTests.test(matching: bannerDescription(of: window)) else { return nil }
        testWindows[key] = (window, test.title)
        return .some(test.group)
    }

    private func bannerDescription(of window: AXUIElement) -> String? {
        let el = findBannerElement(in: window) ?? window
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, "AXAttributedDescription" as CFString, &ref) == .success,
              let val = ref, CFGetTypeID(val) == CFAttributedStringGetTypeID() else { return nil }
        return CFAttributedStringGetString((val as! CFAttributedString)) as String
    }

    func sendTestNotification(groupID: UUID?) {
        let groupLabel = groupID.map { "group \($0.uuidString.prefix(8))" } ?? "default"
        logger.log("Test notification sent — \(groupLabel), observing=\(isObserving)", tag: "Test")
        let title = TestNotification.send()
        activeTests.add(title: title, group: groupID)
        expireTest(title, after: 5)
    }

    /// Treats the banner whose text contains `title` as a test of the All apps settings for
    /// `seconds`, or until `endTest` when nil. Returns false while other tests are up, so a check
    /// watches its banner alone.
    func beginTest(title: String, for seconds: Double?) -> Bool {
        guard activeTests.isEmpty else { return false }
        activeTests.add(title: title, group: nil)
        if let seconds { expireTest(title, after: seconds) }
        return true
    }

    func endTest(_ title: String) {
        testExpiries.removeValue(forKey: title)?.cancel()
        activeTests.remove(title: title)
        testWindows = testWindows.filter { $0.value.title != title }
    }

    func expireTest(_ title: String, after seconds: Double) {
        testExpiries[title]?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.endTest(title) }
        testExpiries[title] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    package func sendBurstTest(count: Int) {
        logger.log("Burst test — sending \(count) back-to-back notifications", tag: "Debug")
        TestNotification.sendBurst(count: count)
    }

    package func sendEdgeCase(_ scenario: TestNotification.Scenario) {
        logger.log("Edge case — \(scenario.label)", tag: "Debug")
        TestNotification.sendCustom(title: scenario.title, body: scenario.body)
    }

    package func dumpBannerDiagnostics() {
        logger.log("════ AX dump start ════", tag: "Debug")
        guard let ncApp else {
            logger.log("No NC handle — not observing (grant Accessibility?)", level: .warn, tag: "Debug")
            return
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ncApp, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else {
            logger.log("Could not read NC windows", level: .warn, tag: "Debug")
            return
        }
        logger.log("NC PID \(ncPid) — \(windows.count) window(s)", tag: "Debug")
        if let host = fallbackHost {
            logger.log("── banner window found by hit testing (not in AXWindows) ──", tag: "Debug")
            dumpAXElement(host, depth: 0)
        } else if let host = rememberedHost, !windows.contains(where: { CFEqual($0, host) }) {
            logger.log("── remembered banner window (not in AXWindows, likely on another desktop) ──", tag: "Debug")
            dumpAXElement(host, depth: 0)
        }
        for (i, w) in windows.enumerated() {
            let banner = findBannerElement(in: w) != nil
            logger.log("── window[\(i)]\(banner ? " (has banner)" : "") ──", tag: "Debug")
            dumpAXElement(w, depth: 0)
        }
        logger.log("════ AX dump end ════", tag: "Debug")
    }

    private func dumpAXElement(_ el: AXUIElement, depth: Int) {
        guard depth < 8 else { return }
        let indent = String(repeating: "· ", count: depth)
        var parts = [indent + (el.stringAttribute(kAXRoleAttribute as String) ?? "?")]
        if let sub = el.stringAttribute(kAXSubroleAttribute as String) { parts.append("[\(sub)]") }
        if let desc = el.stringAttribute("AXAttributedDescription"), !desc.isEmpty {
            parts.append("desc=\(LogPrivacy.describe(desc))")
        }
        if let v = el.stringAttribute(kAXValueAttribute as String), !v.isEmpty {
            parts.append("value=\(LogPrivacy.describe(v))")
        }
        if let p = el.point(), let s = el.size() {
            parts.append("@(\(Int(p.x)),\(Int(p.y)) \(Int(s.width))×\(Int(s.height)))")
        }
        logger.log(parts.joined(separator: " "), tag: "Debug")
        for child in el.children() { dumpAXElement(child, depth: depth + 1) }
    }
}
