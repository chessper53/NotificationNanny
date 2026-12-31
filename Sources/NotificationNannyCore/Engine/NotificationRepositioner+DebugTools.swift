import AppKit
@preconcurrency import ApplicationServices

extension NotificationRepositioner {
    func effectiveTestGroup(for window: AXUIElement) -> UUID?? {
        guard let pending = testGroupID else { return nil }
        if let bound = testBannerWindow {
            return CFEqual(bound, window) ? pending : nil
        }
        if let title = pendingTestTitle, bannerDescription(of: window)?.contains(title) == true {
            testBannerWindow = window
            return pending
        }
        return nil
    }

    private func bannerDescription(of window: AXUIElement) -> String? {
        let el = findBannerElement(in: window) ?? window
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, "AXAttributedDescription" as CFString, &ref) == .success,
              let val = ref, CFGetTypeID(val) == CFAttributedStringGetTypeID() else { return nil }
        return CFAttributedStringGetString((val as! CFAttributedString)) as String
    }

    func sendTestNotification(groupID: UUID?) {
        guard testGroupID == nil else { return }
        testGroupID = .some(groupID)
        testBannerWindow = nil
        let groupLabel = groupID.map { "group \($0.uuidString.prefix(8))" } ?? "default"
        logger.log("Test notification sent — \(groupLabel), observing=\(isObserving)", tag: "Test")
        pendingTestTitle = TestNotification.send()
        expireTest(after: 5)
    }

    /// Treats the banner whose text contains `title` as a test of the All apps settings for
    /// `seconds`, or until `expireTest` or `endTest` when nil. Returns false while another test
    /// is still running.
    func beginTest(title: String, for seconds: Double?) -> Bool {
        guard testGroupID == nil else { return false }
        testGroupID = .some(nil)
        testBannerWindow = nil
        pendingTestTitle = title
        if let seconds { expireTest(after: seconds) }
        return true
    }

    func endTest() {
        testExpiry?.cancel()
        testExpiry = nil
        testGroupID = nil
        testBannerWindow = nil
        pendingTestTitle = nil
    }

    func expireTest(after seconds: Double) {
        testExpiry?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.endTest() }
        testExpiry = item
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
