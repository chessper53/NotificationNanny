import SwiftUI
import AppKit

/// Health status for a diagnostics row.
enum DiagStatus {
    case ok, warn, fail, info
    var icon: String {
        switch self {
        case .ok:   return "checkmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .fail: return "xmark.circle.fill"
        case .info: return "info.circle.fill"
        }
    }
    var color: Color {
        switch self {
        case .ok:   return .green
        case .warn: return .orange
        case .fail: return Color(red: 1, green: 0.3, blue: 0.3)
        case .info: return .secondary
        }
    }
    var badge: String {
        switch self {
        case .ok:   return "[OK]  "
        case .warn: return "[WARN]"
        case .fail: return "[FAIL]"
        case .info: return "[INFO]"
        }
    }
}

struct DiagItem: Identifiable {
    let id = UUID()
    let label: String
    let detail: String
    let status: DiagStatus
}

/// Builds the diagnostics health report shown in the Diagnostics tab and attached to bug reports.
@MainActor
package enum Diagnostics {
    private static let repoURL = "https://github.com/chessper53/NotificationNanny"

    static func collect(settings: AppSettings,
                        repositioner: NotificationRepositioner,
                        launchAtLogin: LaunchAtLogin) -> [DiagItem] {
        var r: [DiagItem] = []

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build   = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let osVer   = ProcessInfo.processInfo.operatingSystemVersionString
        r.append(DiagItem(label: "App version",   detail: "v\(version) (\(build))", status: .info))
        r.append(DiagItem(label: "macOS version", detail: osVer,                    status: .info))

        let bundlePath = Bundle.main.bundlePath
        let installDetail: String
        switch InstallSource.current {
        case .homebrew: installDetail = "Homebrew Cask"
        case .direct:   installDetail = bundlePath.hasPrefix("/Applications") ? "Direct install (/Applications)" : bundlePath
        }
        r.append(DiagItem(label: "Install source", detail: installDetail, status: .info))

        r.append(DiagItem(
            label: "App enabled",
            detail: settings.isEnabled ? "Yes" : "Disabled by user",
            status: settings.isEnabled ? .ok : .warn
        ))

        if settings.isSnoozed, let until = settings.snoozedUntil {
            let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none
            r.append(DiagItem(label: "Snoozed", detail: "Paused until \(f.string(from: until))", status: .warn))
        }

        r.append(DiagItem(
            label: "Accessibility",
            detail: repositioner.hasAccessibilityPermission ? "Granted" : "Not granted — repositioning disabled",
            status: repositioner.hasAccessibilityPermission ? .ok : .fail
        ))

        if settings.customNotificationCenter, settings.customNotificationCenterCover {
            let allowed = CGPreflightScreenCaptureAccess()
            r.append(DiagItem(
                label: "Native panel opening cover",
                detail: allowed ? "Screen Recording granted"
                    : "Screen Recording not granted to NotificationNanny — native panel may flash",
                status: allowed ? .ok : .warn
            ))
        }

        if repositioner.hasAccessibilityPermission {
            r.append(DiagItem(
                label: "Repositioner",
                detail: repositioner.isObserving ? "Active and observing" : "Permission granted but not observing",
                status: repositioner.isObserving ? .ok : .warn
            ))
        }

        r.append(selfCheckItem(repositioner.selfCheck.lastResult))
        if repositioner.isObserving { r.append(bannerVisibilityItem(repositioner.bannerVisibility)) }

        let customBannerActive = settings.shouldUseCustomBanner(for: nil)
        var customReason = ""
        if abs(settings.bannerScale - 1.0) > 0.001 { customReason = "scale \(Int(settings.bannerScale * 100))%" }
        else if settings.hasBannerColor { customReason = "global tint set" }
        else if settings.bannerAnimation != .default { customReason = "animation \(settings.bannerAnimation.label)" }
        r.append(DiagItem(
            label: "Custom banner (global)",
            detail: customBannerActive ? "Active — \(customReason)" : "Off — using system banner",
            status: .info
        ))

        let screens = NSScreen.screens
        let screenNames = screens.enumerated().map { i, s in
            "\(i + 1): \(Int(s.frame.width))x\(Int(s.frame.height))"
        }.joined(separator: ", ")
        r.append(DiagItem(
            label: "Screens",
            detail: "\(screens.count) display\(screens.count == 1 ? "" : "s") — \(screenNames)",
            status: screens.count > 1 ? .info : .ok
        ))

        let dismissDetail = settings.autoDismissSeconds > 0
            ? "\(Int(settings.autoDismissSeconds))s custom timeout"
            : "System default"
        r.append(DiagItem(label: "Auto-dismiss", detail: dismissDetail, status: .info))

        if let main = NSScreen.main {
            let p = settings.placement(for: main)
            let displayLabel = settings.targetDisplayID == 0
                ? (settings.followActiveScreen ? "active screen" : "current screen")
                : "display \(settings.targetDisplayID)"
            let offset = (p.xOffset != 0 || p.yOffset != 0) ? " (offset \(Int(p.xOffset)),\(Int(p.yOffset)))" : ""
            r.append(DiagItem(label: "Default position", detail: "\(p.position.label) on \(displayLabel)\(offset)", status: .info))
        }

        let toggles: [(String, Bool)] = [
            ("Protect desktop widgets", settings.protectDesktopWidgets),
            ("Hold while asleep",       settings.holdWhileAsleep),
            ("Avoid Notification Center panel", settings.avoidNCPanel),
            ("Custom Notification Center", settings.customNotificationCenter),
            ("Widgets in custom Notification Center", settings.customNotificationCenterWidgets),
            ("Native panel cover in custom Notification Center", settings.customNotificationCenterCover),
            ("App filter in custom Notification Center", settings.customNotificationCenterAppFilter),
            ("Follow active screen",    settings.followActiveScreen),
            ("Pause while screen-sharing", settings.pauseWhileStreaming),
        ]
        let onList  = toggles.filter { $0.1 }.map(\.0)
        let offList = toggles.filter { !$0.1 }.map(\.0)
        r.append(DiagItem(
            label: "Behavior",
            detail: "On: \(onList.isEmpty ? "none" : onList.joined(separator: ", "))"
                + "  •  Off: \(offList.isEmpty ? "none" : offList.joined(separator: ", "))",
            status: .info
        ))

        let groupCount = settings.appGroups.count
        let appCount   = settings.appGroups.flatMap(\.appNames).count
        let knownCount = settings.knownAppNames.count
        r.append(DiagItem(
            label: "Exception groups",
            detail: groupCount == 0
                ? "None configured"
                : "\(groupCount) group\(groupCount == 1 ? "" : "s"), \(appCount) app\(appCount == 1 ? "" : "s") assigned, \(knownCount) apps seen",
            status: .info
        ))

        r.append(DiagItem(
            label: "Presets",
            detail: settings.presets.isEmpty ? "None saved" : "\(settings.presets.count) saved",
            status: .info
        ))

        launchAtLogin.refresh()
        r.append(DiagItem(
            label: "Launch at login",
            detail: launchAtLogin.isEnabled ? "Enabled" : "Disabled",
            status: launchAtLogin.isEnabled ? .ok : .info
        ))

        let ncRunning = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first != nil
        r.append(DiagItem(
            label: "Notification Center",
            detail: ncRunning ? "Running" : "Not detected (may be normal)",
            status: ncRunning ? .ok : .warn
        ))

        r.append(crashItem(CrashReports.latest()))

        let allErrors = NannyLogger.shared.entries.filter { $0.level == .error }
        let allWarns  = NannyLogger.shared.entries.filter { $0.level == .warn  }
        if allErrors.isEmpty && allWarns.isEmpty {
            r.append(DiagItem(label: "Session log", detail: "No errors or warnings", status: .ok))
        } else {
            r.append(DiagItem(
                label: "Session log",
                detail: "\(allErrors.count) error\(allErrors.count == 1 ? "" : "s"), \(allWarns.count) warning\(allWarns.count == 1 ? "" : "s") — see logs below",
                status: allErrors.isEmpty ? .warn : .fail
            ))
        }

        return r
    }

    static func selfCheckItem(_ result: SelfCheckResult?) -> DiagItem {
        guard let result else { return DiagItem(label: "Self check", detail: "Not run yet", status: .info) }
        let status: DiagStatus
        switch result.outcome {
        case .passed: status = .ok
        case .failed: status = .fail
        case .inconclusive: status = .info
        }
        return DiagItem(label: "Self check", detail: result.summary, status: status)
    }

    static func bannerVisibilityItem(_ visibility: BannerVisibility) -> DiagItem {
        let label = "Banner visibility"
        switch visibility {
        case .normal:
            return DiagItem(label: label, detail: "Notification Center exposes its banners", status: .ok)
        case .suspect:
            return DiagItem(label: label, detail: "A banner arrived that Accessibility couldn't read", status: .info)
        case .viaHitTest:
            return DiagItem(label: label,
                            detail: "Found by hit testing; Notification Center's window list is stale",
                            status: .warn)
        case .blind:
            return DiagItem(label: label,
                            detail: "Notification Center isn't exposing its banners to Accessibility; restarting the Mac or changing displays usually fixes it",
                            status: .fail)
        }
    }

    /// Opens the prefilled GitHub issue and copies the full report, which may not fit in the URL.
    package static func openBugReport(settings: AppSettings, repositioner: NotificationRepositioner,
                                      launchAtLogin: LaunchAtLogin, title: String = "Bug: ") {
        let items = collect(settings: settings, repositioner: repositioner, launchAtLogin: launchAtLogin)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fullReport(items), forType: .string)
        if let url = bugReportURL(items: items, title: title) { NSWorkspace.shared.open(url) }
    }

    /// macOS keeps crash reports for a while, so an old one alone is no sign of trouble now.
    static func crashItem(_ crash: CrashSummary?, now: Date = Date()) -> DiagItem {
        guard let crash else { return DiagItem(label: "Last crash", detail: "None on record", status: .ok) }
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
        var detail = f.string(from: crash.date)
        if let version = crash.appVersion { detail += ", v\(version)" }
        if let exception = crash.exception { detail += ", \(exception)" }
        if let message = crash.message { detail += ", \(message)" }
        if let frame = crash.frame { detail += " in \(frame)" }
        let recent = now.timeIntervalSince(crash.date) < 7 * 24 * 3600
        return DiagItem(label: "Last crash", detail: detail, status: recent ? .warn : .info)
    }

    static func reportText(_ items: [DiagItem]) -> String {
        let lines = items.map { "\($0.status.badge)  \($0.label): \($0.detail)" }
        let header = "NotificationNanny Diagnostics — \(Date())"
        return ([header, String(repeating: "-", count: header.count)] + lines).joined(separator: "\n")
    }

    /// Full text (diagnostics + logs) suitable for the clipboard.
    static func fullReport(_ items: [DiagItem]) -> String {
        let logs = NannyLogger.shared.exportText()
        var text = reportText(items)
        if let before = NannyLogger.shared.logBefore(CrashReports.latest(), maxLines: 300) {
            text += "\n\n=== Log before the last crash ===\n" + before
        }
        return text + "\n\n=== Activity log ===\n" + (logs.isEmpty ? "(empty)" : logs)
    }

    /// Applies settings parsed from a diagnostics report and returns the changes made.
    @discardableResult
    static func applyReport(_ text: String, to settings: AppSettings) -> [String] {
        var changes: [String] = []

        // Match known labels within the On and Off segments.
        if let detail = value(after: "Behavior:", in: text) {
            let segments = detail.components(separatedBy: "•")
            let onSeg  = segments.first ?? ""
            let offSeg = segments.count > 1 ? segments[1] : ""
            let toggles: [(String, (Bool) -> Void)] = [
                ("Protect desktop widgets",         { settings.protectDesktopWidgets = $0 }),
                ("Hold while asleep",               { settings.holdWhileAsleep = $0 }),
                ("Avoid Notification Center panel", { settings.avoidNCPanel = $0 }),
                ("Widgets in custom Notification Center", { settings.customNotificationCenterWidgets = $0 }),
                ("Native panel cover in custom Notification Center", { settings.customNotificationCenterCover = $0 }),
                ("App filter in custom Notification Center", { settings.customNotificationCenterAppFilter = $0 }),
                ("Custom Notification Center",      { settings.customNotificationCenter = $0 }),
                ("Follow active screen",            { settings.followActiveScreen = $0 }),
                ("Pause while screen-sharing",      { settings.pauseWhileStreaming = $0 }),
            ]
            for (label, apply) in toggles {
                if onSeg.contains(label)  { apply(true);  changes.append("\(label): on") }
                else if offSeg.contains(label) { apply(false); changes.append("\(label): off") }
            }
        }

        if let detail = value(after: "Default position:", in: text),
           let onRange = detail.range(of: " on ") {
            let posLabel = String(detail[..<onRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            if let pos = NotificationPosition.allCases.first(where: { $0.label == posLabel }) {
                let nums = numbers(in: detail, matching: #"offset (-?\d+),(-?\d+)"#)
                let xOff = nums.count > 0 ? nums[0] : 0
                let yOff = nums.count > 1 ? nums[1] : 0
                let rest = String(detail[onRange.upperBound...])
                if rest.contains("active screen") {
                    settings.followActiveScreen = true; settings.targetDisplayID = 0
                } else if let id = numbers(in: rest, matching: #"display (\d+)"#).first {
                    settings.followActiveScreen = false; settings.targetDisplayID = CGDirectDisplayID(id)
                } else {
                    settings.targetDisplayID = 0
                }
                if let main = NSScreen.main {
                    settings.setPlacement(ScreenPlacement(position: pos, xOffset: xOff, yOffset: yOff), for: main)
                }
                changes.append("Default position: \(posLabel)")
            }
        }

        if let detail = value(after: "Auto-dismiss:", in: text) {
            if detail.contains("System default") {
                settings.autoDismissSeconds = 0; changes.append("Auto-dismiss: system default")
            } else if let secs = numbers(in: detail, matching: #"(\d+)s"#).first {
                settings.autoDismissSeconds = secs; changes.append("Auto-dismiss: \(Int(secs))s")
            }
        }

        if let detail = value(after: "Custom banner (global):", in: text) {
            if let pct = numbers(in: detail, matching: #"scale (\d+)%"#).first {
                settings.bannerScale = pct / 100; changes.append("Banner scale: \(Int(pct))%")
            } else if detail.contains("Off") {
                settings.bannerScale = 1.0
            }
        }

        return changes
    }

    /// The text following `label` up to the end of that line, trimmed.
    private static func value(after label: String, in text: String) -> String? {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if let r = line.range(of: label) {
                return String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    /// Numeric captures from the first regex match in `text`.
    private static func numbers(in text: String, matching pattern: String) -> [Double] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return [] }
        return (1..<m.numberOfRanges).compactMap { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : Double(ns.substring(with: r))
        }
    }

    /// Prefills a bug report with diagnostics and capped logs to stay within URL limits.
    static func bugReportURL(items: [DiagItem], title: String = "Bug: ") -> URL? {
        let diag = reportText(items)
        let allLogs = NannyLogger.shared.exportText()
        // Include the session that crashed, which may precede the current log.
        let crashLog = NannyLogger.shared.logBefore(CrashReports.latest(), maxLines: 300)
        let logCap = crashLog == nil ? 3000 : 1000
        let logSection: String
        if allLogs.isEmpty {
            logSection = "(no log entries)"
        } else if allLogs.count > logCap {
            logSection = "…(truncated — full log copied to your clipboard, please paste below)\n"
                + String(allLogs.suffix(logCap))
        } else {
            logSection = allLogs
        }

        var body = """
        ## Describe the bug
        <!-- What happened? What did you expect? Steps to reproduce. -->


        ## Diagnostics
        ```
        \(diag)
        ```

        ## Logs
        ```
        \(logSection)
        ```
        """
        if let crashLog {
            body += """


            ## Log before the last crash
            ```
            \(String(crashLog.suffix(2500)))
            ```
            """
        }

        var comps = URLComponents(string: "\(repoURL)/issues/new")
        comps?.queryItems = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "labels", value: "bug"),
            URLQueryItem(name: "body", value: body),
        ]
        return comps?.url
    }
}
