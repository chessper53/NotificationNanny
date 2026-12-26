import Foundation
import Testing
@testable import NotificationNannyCore

/// NotificationNanny asks for only what it uses, and points to the pane each macOS keeps it in.
@Suite("Privacy access") @MainActor
struct PrivacyAccessTests {

    private func version(_ major: Int, _ minor: Int) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
    }

    @Test func pane_followsTheMacOSVersion() {
        #expect(ControlPermission.pane(for: version(14, 6)) == .accessibility)
        #expect(ControlPermission.pane(for: version(26, 4)) == .accessibility)
        #expect(ControlPermission.pane(for: version(27, 0)) == .deviceControl)
        #expect(ControlPermission.pane(for: version(27, 2)) == .deviceControl)
        #expect(ControlPermission.pane(for: version(27, 3)) == .protectionOverride)
        #expect(ControlPermission.pane(for: version(28, 0)) == .protectionOverride)
    }

    @Test func olderMacs_keepTheLinkThatWorksThere() {
        let old = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        #expect(ControlPermission.settingsURL(for: .accessibility).absoluteString == old)
        #expect(ControlPermission.settingsURL(for: .deviceControl).absoluteString == old)
    }

    @Test func macOS27_3_opensPrivacyAndSecurity() {
        #expect(ControlPermission.settingsURL(for: .protectionOverride).absoluteString
                == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")
    }

    @Test func steps_onlyWhereTheSystemPromptNoLongerLeadsThere() {
        #expect(ControlPermission.steps(for: .accessibility) == nil)
        #expect(ControlPermission.steps(for: .deviceControl)?.contains("Device Control and Data Access") == true)
        #expect(ControlPermission.steps(for: .protectionOverride)?.contains("System & App Protection Override") == true)
    }

    @Test func removing_usesTheServiceNamesTccutilKnows() {
        #expect(PermissionReset.Service.accessibility.rawValue == "Accessibility")
        #expect(PermissionReset.Service.screenRecording.rawValue == "ScreenCapture")
    }

    private func makeSettings(_ ud: UserDefaults) -> AppSettings {
        AppSettings(defaults: ud, knownAppsFileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).json"))
    }

    @Test func removedPauseDuringFocus_isClearedFromStoredSettings() {
        let ud = UserDefaults(suiteName: "NotificationNannyTests_\(UUID().uuidString)")!
        ud.set(true, forKey: "pauseDuringFocus")
        _ = makeSettings(ud)
        #expect(ud.object(forKey: "pauseDuringFocus") == nil)
    }

    @Test func backupWithPauseDuringFocus_stillImports() throws {
        let ud = UserDefaults(suiteName: "NotificationNannyTests_\(UUID().uuidString)")!
        let s = makeSettings(ud)
        let old = """
        {"schemaVersion": 3, "placements": {}, "targetDisplayID": 0, "autoDismissSeconds": 0,
         "bannerScale": 1.0, "pauseWhileStreaming": true, "pauseDuringFocus": true, "appGroups": [], "presets": []}
        """
        try s.importData(Data(old.utf8))
        #expect(s.pauseWhileStreaming)
        #expect(ud.object(forKey: "pauseDuringFocus") == nil)
    }
}
