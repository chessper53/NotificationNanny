import Foundation

enum UpdateChecker {
    private struct Release: Decodable {
        let tagName: String
        enum CodingKeys: String, CodingKey { case tagName = "tag_name" }
    }

    /// The version of the latest GitHub release without its leading v, or nil when the request fails.
    static func fetchLatestVersion() async -> String? {
        guard let url = URL(string: "https://api.github.com/repos/chessper53/NotificationNanny/releases/latest")
        else { return nil }
        do {
            var req = URLRequest(url: url)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, _) = try await URLSession.shared.data(for: req)
            let release = try JSONDecoder().decode(Release.self, from: data)
            return release.tagName.hasPrefix("v") ? String(release.tagName.dropFirst()) : release.tagName
        } catch {
            return nil
        }
    }
}

package enum AppVersion {
    /// The running app's version, or nil for a build whose version was never filled in.
    package static var running: String? {
        guard let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              !version.hasPrefix("$"), !version.isEmpty else { return nil }
        return version
    }

    /// Compares dotted numbers, so 8.0.10 is newer than 8.0.9 and 8.1 equals 8.1.0.
    package static func isNewer(_ candidate: String, than current: String) -> Bool {
        let parse: (String) -> [Int] = { $0.split(separator: ".").compactMap { Int($0) } }
        let l = parse(candidate), c = parse(current)
        for i in 0..<max(l.count, c.count) {
            let lv = i < l.count ? l[i] : 0
            let cv = i < c.count ? c[i] : 0
            if lv > cv { return true }
            if lv < cv { return false }
        }
        return false
    }

    /// False for scripted runs and builds outside the app bundle, which must not check for
    /// updates or keep update state.
    package static var isUserRun: Bool {
        let env = ProcessInfo.processInfo.environment
        return Bundle.main.bundleIdentifier == "com.notificationnanny.app"
            && env["NN_E2E_DIRECTORY"] == nil && env["NN_LAB"] != "1"
    }
}
