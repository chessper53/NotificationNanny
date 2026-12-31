import CoreGraphics
import Foundation
import Testing
@testable import NotificationNannyCore

@Suite("Notification Center Accessibility health")
struct NCAccessibilityHealthTests {

    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func blind() -> NCAccessibilityHealth {
        var health = NCAccessibilityHealth()
        health.recordFailure(at: start, hostOnScreen: true, listHasWindow: false)
        return health
    }

    /// Records a failure `seconds` after the start and returns whether it began an episode.
    private func fail(_ health: inout NCAccessibilityHealth, after seconds: TimeInterval = 0,
                      host: Bool = true, listed: Bool = true) -> Bool {
        health.recordFailure(at: start.addingTimeInterval(seconds), hostOnScreen: host, listHasWindow: listed)
    }

    /// Takes every remaining step.
    private func steps(_ health: inout NCAccessibilityHealth) -> [NCAccessibilityHealth.Step] {
        var taken: [NCAccessibilityHealth.Step] = []
        while let step = health.nextStep() { taken.append(step) }
        return taken
    }

    // MARK: Detector

    @Test func oneFailureWithAListedWindow_isNotBlind() {
        var health = NCAccessibilityHealth()
        let started = fail(&health)
        #expect(!started)
        #expect(!health.isBlind)
        #expect(health.isTracking)
    }

    @Test func twoFailuresWithinTenMinutes_areBlind() {
        var health = NCAccessibilityHealth()
        _ = fail(&health)
        let started = fail(&health, after: 599)
        #expect(started)
        #expect(health.isBlind)
    }

    @Test func failuresFurtherApartThanTenMinutes_areNotBlind() {
        var health = NCAccessibilityHealth()
        _ = fail(&health)
        let started = fail(&health, after: 601)
        #expect(!started)
        #expect(!health.isBlind)
        #expect(health.failures.count == 1)
    }

    @Test func oneFailureWithNoListedWindow_isBlind() {
        var health = NCAccessibilityHealth()
        let started = fail(&health, listed: false)
        #expect(started)
        #expect(health.isBlind)
    }

    @Test func failuresWithoutAHostOnScreen_areIgnored() {
        var health = NCAccessibilityHealth()
        let first = fail(&health, host: false, listed: false)
        let second = fail(&health, after: 10, host: false)
        #expect(!first && !second)
        #expect(!health.isBlind)
        #expect(!health.isTracking)
    }

    @Test func failuresOfOneBanner_countOnce() {
        var health = NCAccessibilityHealth()
        _ = fail(&health)
        _ = fail(&health, after: 2)
        #expect(!health.isBlind)
        _ = fail(&health, after: 7)
        #expect(health.isBlind)
    }

    @Test func anEpisodeStartsOnce() {
        var health = blind()
        let again = fail(&health, after: 30, listed: false)
        #expect(!again)
        #expect(health.isBlind)
    }

    @Test func aNormalBanner_resetsAPendingFailure() {
        var health = NCAccessibilityHealth()
        _ = fail(&health)
        let ended = health.bannerSeen()
        #expect(!ended)
        let started = fail(&health, after: 60)
        #expect(!started)
        #expect(!health.isBlind)
    }

    @Test func aNormalBanner_endsAnEpisode() {
        var health = blind()
        _ = health.nextStep()
        let ended = health.bannerSeen()
        #expect(ended)
        #expect(health == NCAccessibilityHealth())
        let again = health.bannerSeen()
        #expect(!again)
    }

    @Test func placeholders_areNonWindowsWithoutSubrole() {
        #expect(NCAccessibilityHealth.isPlaceholder(role: "AXApplication", subrole: nil))
        #expect(NCAccessibilityHealth.isPlaceholder(role: nil, subrole: ""))
        #expect(!NCAccessibilityHealth.isPlaceholder(role: "AXWindow", subrole: nil))
        #expect(!NCAccessibilityHealth.isPlaceholder(role: "AXGroup", subrole: "AXNotificationCenterBanner"))
    }

    // MARK: Recovery ladder

    @Test func stepsRunInOrderOncePerEpisode() {
        var health = blind()
        let first = health.nextStep()
        let second = health.nextStep()
        #expect(first == .reattach && second == .discover)
        #expect(!health.needsReport)
        let rest = steps(&health)
        #expect(rest == [.report])
        #expect(health.needsReport)
        _ = fail(&health, after: 60, listed: false)
        let later = steps(&health)
        #expect(later == [])
    }

    @Test func noStepsWhileHealthy() {
        var health = NCAccessibilityHealth()
        _ = fail(&health)
        let taken = steps(&health)
        #expect(taken == [])
        #expect(health.stepsTaken.isEmpty)
    }

    @Test func aFallbackHost_holdsTheLadderAndTheWarning() {
        var health = blind()
        _ = health.nextStep()
        _ = health.nextStep()
        health.fallbackHostFound()
        let held = steps(&health)
        #expect(held == [])
        #expect(!health.needsReport)
        health.fallbackHostLost()
        let after = steps(&health)
        #expect(after == [.report])
        #expect(health.needsReport)
    }

    @Test func losingTheFallbackAfterTheReport_warnsAgain() {
        var health = blind()
        _ = steps(&health)
        health.fallbackHostFound()
        #expect(!health.needsReport)
        health.fallbackHostLost()
        #expect(health.needsReport)
    }

    @Test func recovery_clearsTheWarningAndAllowsANewEpisode() {
        var health = blind()
        _ = steps(&health)
        #expect(health.needsReport)
        health.bannerSeen()
        #expect(!health.needsReport)
        #expect(!health.isTracking)
        _ = fail(&health, after: 900, listed: false)
        let again = steps(&health)
        #expect(again == [.reattach, .discover, .report])
    }

    // MARK: Inputs

    private func window(pid: Int32, owner: String = "Notification Center", layer: Int = 21,
                        alpha: Double = 1, size: CGSize = CGSize(width: 1512, height: 982)) -> [String: Any] {
        [
            kCGWindowOwnerPID as String: NSNumber(value: pid),
            kCGWindowOwnerName as String: owner,
            kCGWindowLayer as String: NSNumber(value: layer),
            kCGWindowAlpha as String: NSNumber(value: alpha),
            kCGWindowBounds as String: ["X": 0, "Y": 0, "Width": size.width, "Height": size.height],
        ]
    }

    private let screens = [CGSize(width: 1512, height: 982)]

    @Test func hostOnScreen_needsAScreenSizedRaisedVisibleNCWindow() {
        let host = NCAccessibilityHealth.hasOnScreenHost
        #expect(host([window(pid: 42)], 42, screens))
        #expect(host([window(pid: 7)], 0, screens))
        #expect(!host([window(pid: 7, owner: "Finder")], 42, screens))
        #expect(!host([window(pid: 42, layer: 0)], 42, screens))
        #expect(!host([window(pid: 42, alpha: 0)], 42, screens))
        #expect(!host([window(pid: 42, size: CGSize(width: 372, height: 100))], 42, screens))
        #expect(!host([], 42, screens))
    }

    @Test func probePoints_areTopRightOfEachDisplayInAXCoordinates() {
        let primary = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let above = CGRect(x: 0, y: 982, width: 1920, height: 1080)
        let points = NCAccessibilityHealth.probePoints(displays: [primary, above], primaryHeight: 982,
                                                       extra: [CGPoint(x: 1332, y: 70), CGPoint(x: 100, y: 500)])
        #expect(points == [
            CGPoint(x: 1332, y: 70), CGPoint(x: 1332, y: 150),
            CGPoint(x: 1740, y: -1010), CGPoint(x: 1740, y: -930),
            CGPoint(x: 100, y: 500),
        ])
    }

    @Test func listSummary_findsWindowsAndTheSystemDialog() {
        let stale = NCAccessibilityHealth.listHasWindow(roles: [(role: "AXApplication", subrole: nil)])
        #expect(!stale.window && !stale.systemDialog)
        let healthy = NCAccessibilityHealth.listHasWindow(roles: [(role: "AXWindow", subrole: "AXSystemDialog")])
        #expect(healthy.window && healthy.systemDialog)
        let other = NCAccessibilityHealth.listHasWindow(roles: [(role: "AXWindow", subrole: "AXStandardWindow")])
        #expect(other.window && !other.systemDialog)
    }

    // MARK: Host window search

    final class Node: AccessibilityNode {
        let role: String?
        let subrole: String?
        let pid: pid_t
        let parent: Node?

        init(_ role: String?, _ subrole: String? = nil, pid: pid_t = 42, parent: Node? = nil) {
            self.role = role
            self.subrole = subrole
            self.pid = pid
            self.parent = parent
        }
    }

    /// The healthy banner path: window, hosting view, group, scroll area, list, banner.
    private func bannerPath(windowSubrole: String = "AXSystemDialog", pid: pid_t = 42) -> (Node, Node) {
        let window = Node("AXWindow", windowSubrole, pid: pid)
        let hosting = Node("AXGroup", "AXHostingView", pid: pid, parent: window)
        let group = Node("AXGroup", pid: pid, parent: hosting)
        let scroll = Node("AXScrollArea", pid: pid, parent: group)
        let list = Node("AXGroup", pid: pid, parent: scroll)
        return (Node("AXGroup", "AXNotificationCenterBanner", pid: pid, parent: list), window)
    }

    @Test func hostWindow_walksUpToTheSystemDialog() {
        let (banner, window) = bannerPath()
        #expect(NCAccessibilityHealth.hostWindow(above: banner, ncPid: 42) === window)
    }

    @Test func hostWindow_rejectsOtherProcesses() {
        let (banner, _) = bannerPath(pid: 7)
        #expect(NCAccessibilityHealth.hostWindow(above: banner, ncPid: 42) == nil)
        #expect(NCAccessibilityHealth.hostWindow(above: banner, ncPid: 0) == nil)
    }

    @Test func hostWindow_rejectsOtherWindowKinds() {
        let (banner, _) = bannerPath(windowSubrole: "AXStandardWindow")
        #expect(NCAccessibilityHealth.hostWindow(above: banner, ncPid: 42) == nil)
    }

    @Test func hostWindow_stopsAtTheTopOrTheDepthLimit() {
        let orphan = Node("AXGroup", parent: Node("AXApplication"))
        #expect(NCAccessibilityHealth.hostWindow(above: orphan, ncPid: 42) == nil)
        let (banner, _) = bannerPath()
        #expect(NCAccessibilityHealth.hostWindow(above: banner, ncPid: 42, maxDepth: 3) == nil)
        let window = Node("AXWindow", "AXSystemDialog")
        #expect(NCAccessibilityHealth.hostWindow(above: window, ncPid: 42) === window)
    }

    // MARK: Diagnostics

    @MainActor @Test func diagnosticsRow_followsVisibility() {
        #expect(Diagnostics.bannerVisibilityItem(.normal).status == .ok)
        #expect(Diagnostics.bannerVisibilityItem(.suspect).status == .info)
        #expect(Diagnostics.bannerVisibilityItem(.viaHitTest).status == .warn)
        let blind = Diagnostics.bannerVisibilityItem(.blind)
        #expect(blind.status == .fail)
        #expect(blind.detail.contains("restarting the Mac or changing displays"))
    }
}
