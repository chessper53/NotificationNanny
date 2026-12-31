import CoreGraphics
import Foundation

/// Tracks whether Notification Center still exposes its banners to Accessibility.
///
/// Notification Center can keep drawing banners while its window list holds only an empty
/// placeholder, so every arrival exhausts the readiness gate. The detector only consumes events
/// from that failing path; a healthy session never feeds it.
struct NCAccessibilityHealth: Equatable {
    /// Recovery steps, each taken at most once per blind episode, in this order.
    enum Step: CaseIterable, Hashable {
        case reattach, discover, report
    }

    /// Two failures within this many seconds mean blind.
    static let failureWindow: TimeInterval = 600
    /// One banner can exhaust the gate more than once; closer failures count as one.
    static let failureSpacing: TimeInterval = 5

    private(set) var failures: [Date] = []
    private(set) var isBlind = false
    private(set) var stepsTaken: Set<Step> = []
    /// A host window found by hit testing is handling banners for now.
    private(set) var hasFallbackHost = false

    /// Whether the user should be told banners can't be seen.
    var needsReport: Bool { isBlind && stepsTaken.contains(.report) && !hasFallbackHost }

    /// Whether anything is being tracked; false keeps the healthy path free of work.
    var isTracking: Bool { isBlind || !failures.isEmpty || hasFallbackHost }

    /// Whether an element that exhausted the readiness gate looks like the stale placeholder.
    static func isPlaceholder(role: String?, subrole: String?) -> Bool {
        role != "AXWindow" && (subrole ?? "").isEmpty
    }

    /// Records an arrival that exhausted the readiness gate; returns true when it starts an episode.
    @discardableResult
    mutating func recordFailure(at now: Date, hostOnScreen: Bool, listHasWindow: Bool) -> Bool {
        guard hostOnScreen else { return false }
        failures.removeAll { now.timeIntervalSince($0) > Self.failureWindow }
        if failures.last.map({ now.timeIntervalSince($0) >= Self.failureSpacing }) ?? true {
            failures.append(now)
        }
        guard !isBlind, failures.count >= 2 || !listHasWindow else { return false }
        isBlind = true
        return true
    }

    /// The next step to try now, marked as taken; nil while a fallback host works or all are used.
    mutating func nextStep() -> Step? {
        guard isBlind, !hasFallbackHost,
              let step = Step.allCases.first(where: { !stepsTaken.contains($0) }) else { return nil }
        stepsTaken.insert(step)
        return step
    }

    mutating func fallbackHostFound() { hasFallbackHost = true }

    mutating func fallbackHostLost() { hasFallbackHost = false }

    /// A banner was read from the window list; returns true when that ends a blind episode.
    @discardableResult
    mutating func bannerSeen() -> Bool {
        guard isTracking else { return false }
        let wasBlind = isBlind
        self = NCAccessibilityHealth()
        return wasBlind
    }

    // MARK: Inputs

    /// Whether Notification Center has a roughly screen sized window on screen, from
    /// CGWindowListCopyWindowInfo entries.
    static func hasOnScreenHost(windowInfo: [[String: Any]], ncPid: pid_t, screenSizes: [CGSize]) -> Bool {
        windowInfo.contains { info in
            let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            let owner = info[kCGWindowOwnerName as String] as? String
            guard (ncPid > 0 && pid == ncPid) || owner == "Notification Center" else { return false }
            guard ((info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0) > 0 else { return false }
            if let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha <= 0 { return false }
            if let onScreen = info[kCGWindowIsOnscreen as String] as? Bool, !onScreen { return false }
            guard let raw = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return false }
            return screenSizes.contains {
                bounds.width >= $0.width * 0.75 && bounds.height >= $0.height * 0.75
            }
        }
    }

    /// Where macOS puts arriving banners, in Accessibility coordinates: the top right of each
    /// given display, followed by `extra` points.
    static func probePoints(displays: [CGRect], primaryHeight: CGFloat, extra: [CGPoint] = []) -> [CGPoint] {
        var points: [CGPoint] = []
        for frame in displays {
            let top = primaryHeight - frame.maxY
            for y in [70, 150] as [CGFloat] {
                points.append(CGPoint(x: frame.maxX - 180, y: top + y))
            }
        }
        for point in points + extra where !points.contains(point) { points.append(point) }
        return points
    }

    /// What the window list holds, from each entry's role and subrole.
    static func listHasWindow(roles: [(role: String?, subrole: String?)]) -> (window: Bool, systemDialog: Bool) {
        let windows = roles.filter { $0.role == "AXWindow" }
        return (!windows.isEmpty, windows.contains { $0.subrole == "AXSystemDialog" })
    }

    /// The Notification Center system dialog window above a hit tested element, or nil.
    static func hostWindow<Node: AccessibilityNode>(above hit: Node, ncPid: pid_t, maxDepth: Int = 12) -> Node? {
        guard ncPid > 0, hit.pid == ncPid else { return nil }
        var node: Node? = hit
        for _ in 0..<maxDepth {
            guard let current = node else { return nil }
            if current.role == "AXWindow" {
                return current.subrole == "AXSystemDialog" ? current : nil
            }
            node = current.parent
        }
        return nil
    }
}

/// The parts of an Accessibility element the host window search reads.
protocol AccessibilityNode {
    var role: String? { get }
    var subrole: String? { get }
    var pid: pid_t { get }
    var parent: Self? { get }
}
