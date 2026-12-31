import CoreGraphics
import Foundation

/// The macOS release the app last ran on.
package struct OSRelease: Codable, Equatable, Sendable {
    /// Marketing version, such as 26.6 or 26.6.1.
    package var version: String
    /// Build number from the kernel, such as 25G84; it changes with every update, including
    /// security responses that keep the version.
    package var build: String

    package init(version: String, build: String) {
        self.version = version
        self.build = build
    }

    package static var current: OSRelease {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let version = v.patchVersion > 0
            ? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
            : "\(v.majorVersion).\(v.minorVersion)"
        return OSRelease(version: version, build: kernelBuild() ?? "")
    }

    private static func kernelBuild() -> String? {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
}

/// Pure rules of the self check that runs after a macOS update; the AX side only collects an
/// `Observation`.
package enum SelfCheck {
    package enum Step: String, Codable, CaseIterable, Sendable {
        /// Found the test banner in Notification Center.
        case sawBanner
        /// Read its app name and title.
        case readContent
        /// Moved it to its place, or showed the custom banner for it.
        case applied
    }

    package enum Inconclusive: String, Codable, Sendable {
        /// macOS may not show banners for the sender, so a missing banner proves nothing.
        case bannersOff
        /// The Notification Center panel was open, which takes banners over.
        case panelOpen
        /// An automatic check saw no banner, perhaps because of a Focus; it runs once more.
        case bannerMissed
        /// Screen sharing paused NotificationNanny, so macOS kept its banners.
        case screenSharing
        /// The app may not post notifications, and an automatic check never falls back to a
        /// script.
        case notificationsNotAllowed
    }

    package enum Outcome: Codable, Equatable, Sendable {
        case passed
        case failed(Step)
        case inconclusive(Inconclusive)
    }

    package enum Trigger: String, Codable, Sendable {
        case osUpdate, manual
    }

    package enum Handling: Equatable, Sendable {
        case move(expected: CGRect?)
        case custom
    }

    /// What the engine saw of the test banner at one moment.
    package struct Observation: Equatable, Sendable {
        package var sawBanner = false
        package var appName: String?
        package var title: String?
        package var handling: Handling = .move(expected: nil)
        /// The banner's AX frame, top left origin.
        package var bannerFrame: CGRect?
        package var overlayShown = false
        package var panelOpen = false

        package init(sawBanner: Bool = false, appName: String? = nil, title: String? = nil,
                     handling: Handling = .move(expected: nil), bannerFrame: CGRect? = nil,
                     overlayShown: Bool = false, panelOpen: Bool = false) {
            self.sawBanner = sawBanner
            self.appName = appName
            self.title = title
            self.handling = handling
            self.bannerFrame = bannerFrame
            self.overlayShown = overlayShown
            self.panelOpen = panelOpen
        }
    }

    /// Native placement settles within a few points; a banner macOS ignored is hundreds away.
    package static let frameTolerance: CGFloat = 16
    package static let timeout: TimeInterval = 8
    /// After the engine attaches at launch, so the first sweeps are done.
    package static let launchDelay: TimeInterval = 5

    /// A changed build on any launch but the first.
    package static func osChanged(previous: OSRelease?, current: OSRelease) -> Bool {
        guard let previous else { return false }
        return previous != current
    }

    /// Four hex digits that tell this run's banner apart from any other notification.
    package static func makeToken() -> String {
        String(format: "%04X", UInt16.random(in: .min ... .max))
    }

    /// The check's own banner: its title and this run's marker, sent by one of `senders`.
    package static func isOwnBanner(description: String, sender: String?, title: String, marker: String,
                                    senders: [String]) -> Bool {
        guard description.contains(title), description.contains(marker),
              let sender = sender?.trimmingCharacters(in: .whitespaces), !sender.isEmpty else { return false }
        return senders.contains { $0.caseInsensitiveCompare(sender) == .orderedSame }
    }

    /// Whether the banner lies inside the expected frame, allowing `tolerance` on every side.
    package static func frameMatches(_ actual: CGRect, expected: CGRect,
                                     tolerance: CGFloat = frameTolerance) -> Bool {
        let allowed = expected.insetBy(dx: -tolerance, dy: -tolerance)
        return abs(actual.minX - expected.minX) <= tolerance
            && actual.minY >= allowed.minY && actual.maxY <= allowed.maxY
    }

    /// A failure while screen sharing paused the app says nothing about the app.
    package static func evaluate(_ o: Observation, expectedTitle: String, bannersAllowed: Bool?,
                                 pausedByEnvironment: Bool, tolerance: CGFloat = frameTolerance) -> Outcome {
        let outcome = evaluate(o, expectedTitle: expectedTitle, bannersAllowed: bannersAllowed, tolerance: tolerance)
        if pausedByEnvironment, case .failed = outcome { return .inconclusive(.screenSharing) }
        return outcome
    }

    package static func evaluate(_ o: Observation, expectedTitle: String, bannersAllowed: Bool?,
                                 tolerance: CGFloat = frameTolerance) -> Outcome {
        guard o.sawBanner else {
            return bannersAllowed == false ? .inconclusive(.bannersOff) : .failed(.sawBanner)
        }
        if o.panelOpen { return .inconclusive(.panelOpen) }
        guard let app = o.appName, !app.trimmingCharacters(in: .whitespaces).isEmpty,
              let title = o.title, title.localizedCaseInsensitiveContains(expectedTitle) else {
            return .failed(.readContent)
        }
        switch o.handling {
        case .custom:
            return o.overlayShown ? .passed : .failed(.applied)
        case .move(let expected):
            guard let expected, let frame = o.bannerFrame,
                  frameMatches(frame, expected: expected, tolerance: tolerance) else { return .failed(.applied) }
            return .passed
        }
    }

    /// How many steps an observation passed, to keep the furthest one over the whole check.
    package static func progress(_ o: Observation, expectedTitle: String, tolerance: CGFloat = frameTolerance) -> Int {
        switch evaluate(o, expectedTitle: expectedTitle, bannersAllowed: nil, tolerance: tolerance) {
        case .passed: return Step.allCases.count
        case .failed(let step): return Step.allCases.firstIndex(of: step) ?? 0
        case .inconclusive: return 1
        }
    }

    /// Why the check can't run now, or nil when it can.
    package enum Blocker: String, Sendable {
        case disabled, snoozed, noAccessibility, screenAsleepOrLocked, screenSharing
    }

    package static func blocker(enabled: Bool, snoozed: Bool, accessibility: Bool,
                                screenAsleepOrLocked: Bool, pausedByEnvironment: Bool = false) -> Blocker? {
        if !enabled { return .disabled }
        if snoozed { return .snoozed }
        if !accessibility { return .noAccessibility }
        if screenAsleepOrLocked { return .screenAsleepOrLocked }
        if pausedByEnvironment { return .screenSharing }
        return nil
    }

    /// The menu warns only about a failure on this macOS build with this app version, so an
    /// update of either clears it.
    package static func showsWarning(_ result: SelfCheckResult?, os: OSRelease, appVersion: String) -> Bool {
        guard let result, case .failed = result.outcome else { return false }
        return result.os == os && result.appVersion == appVersion
    }
}

package struct SelfCheckResult: Codable, Equatable, Sendable {
    package var outcome: SelfCheck.Outcome
    package var os: OSRelease
    package var appVersion: String
    package var date: Date
    package var trigger: SelfCheck.Trigger
    /// Whether the check expected a moved banner or a custom one.
    package var customBanner: Bool

    package init(outcome: SelfCheck.Outcome, os: OSRelease, appVersion: String, date: Date,
                 trigger: SelfCheck.Trigger, customBanner: Bool) {
        self.outcome = outcome
        self.os = os
        self.appVersion = appVersion
        self.date = date
        self.trigger = trigger
        self.customBanner = customBanner
    }

    /// English line for logs and bug reports.
    package var summary: String {
        let what: String
        switch outcome {
        case .passed: what = "passed"
        case .failed(.sawBanner): what = "failed: did not see the test banner"
        case .failed(.readContent): what = "failed: could not read the test banner"
        case .failed(.applied): what = customBanner ? "failed: custom banner not shown" : "failed: banner not moved to its place"
        case .inconclusive(.bannersOff): what = "inconclusive: banners may be off for the sender"
        case .inconclusive(.panelOpen): what = "inconclusive: Notification Center was open"
        case .inconclusive(.bannerMissed): what = "inconclusive: did not see the test banner, will check again"
        case .inconclusive(.screenSharing): what = "inconclusive: paused while screen sharing"
        case .inconclusive(.notificationsNotAllowed): what = "inconclusive: notifications not allowed, skipped"
        }
        let f = ISO8601DateFormatter()
        return "\(what) on macOS \(os.version) (\(os.build)), v\(appVersion), \(trigger.rawValue), \(f.string(from: date))"
    }
}

/// Self check state in UserDefaults. It is bookkeeping, not a setting, so backups leave it out.
package struct SelfCheckStore {
    package enum Key {
        package static let lastOS = "selfCheckLastOS"
        package static let lastResult = "selfCheckLastResult"
        package static let pending = "selfCheckPending"
        package static let missRetried = "selfCheckMissRetried"
        package static let rearmed = "selfCheckRearmed"
    }

    let defaults: UserDefaults

    package init(defaults: UserDefaults) { self.defaults = defaults }

    package var lastOS: OSRelease? {
        get { decode(Key.lastOS) }
        nonmutating set { encode(newValue, Key.lastOS) }
    }

    package var lastResult: SelfCheckResult? {
        get { decode(Key.lastResult) }
        nonmutating set { encode(newValue, Key.lastResult) }
    }

    /// A macOS change was seen and no automatic check has run for it yet.
    package var pending: Bool {
        get { defaults.bool(forKey: Key.pending) }
        nonmutating set {
            setFlag(newValue, Key.pending)
        }
    }

    /// The automatic check for this release already used its one retry after a missing banner.
    package var missRetried: Bool {
        get { defaults.bool(forKey: Key.missRetried) }
        nonmutating set { setFlag(newValue, Key.missRetried) }
    }

    /// The automatic check for this release was already armed again after an unusable run.
    package var rearmed: Bool {
        get { defaults.bool(forKey: Key.rearmed) }
        nonmutating set { setFlag(newValue, Key.rearmed) }
    }

    /// Records the running release and returns whether a check is due for it.
    @discardableResult
    package func noteLaunch(on current: OSRelease) -> Bool {
        if SelfCheck.osChanged(previous: lastOS, current: current) {
            pending = true
            missRetried = false
            rearmed = false
        }
        if lastOS != current { lastOS = current }
        return pending
    }

    private func setFlag(_ value: Bool, _ key: String) {
        if value { defaults.set(true, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    private func decode<T: Decodable>(_ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func encode<T: Encodable>(_ value: T?, _ key: String) {
        guard let value, let data = try? JSONEncoder().encode(value) else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(data, forKey: key)
    }
}
