import AppKit
import SwiftUI
import Testing
@testable import NotificationNannyCore

/// A background color shows at its strength: exactly the color at full strength, the default.
@Suite("Banner tint strength") @MainActor
struct BannerTintStrengthTests {

    private func makeSettings() -> (AppSettings, UserDefaults) {
        let name = "NotificationNannyTests_\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: name)!
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).json")
        return (AppSettings(defaults: ud, knownAppsFileURL: url), ud)
    }

    private func alpha(_ color: Color) -> CGFloat? {
        NSColor(color).usingColorSpace(.sRGB)?.alphaComponent
    }

    @Test func tintSavedWithoutStrength_keepsItsOldLook() throws {
        let tint = try JSONDecoder().decode(BannerTint.self, from: Data(#"{"r": 1, "g": 0.8, "b": 0}"#.utf8))
        #expect(tint.strength == BannerTint.legacyStrength)
    }

    @Test func colorSavedBeforeStrength_keepsItsOldLook() {
        let (_, ud) = makeSettings()
        ud.set(1.0, forKey: "bannerColorR"); ud.set(0.8, forKey: "bannerColorG"); ud.set(0.0, forKey: "bannerColorB")
        ud.set(true, forKey: "hasBannerColor")
        let s = AppSettings(defaults: ud, knownAppsFileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).json"))
        #expect(s.bannerTint?.strength == BannerTint.legacyStrength)
    }

    @Test func vividWideGamutColor_isKept() throws {
        let p3Green = Color(.displayP3, red: 0, green: 1, blue: 0)
        let tint = BannerTint(p3Green)
        // Beyond sRGB: its red goes below zero.
        #expect(tint.r < -0.1)
        let back = try #require(NSColor(tint.color).usingColorSpace(.displayP3))
        #expect(abs(back.greenComponent - 1) < 0.01 && abs(back.redComponent) < 0.01)
        let decoded = try JSONDecoder().decode(BannerTint.self, from: try JSONEncoder().encode(tint))
        #expect(decoded == tint)
    }

    @Test func srgbColor_storesTheSameNumbersAsBefore() {
        let tint = BannerTint(Color(red: 1, green: 0.58, blue: 0))
        #expect(abs(tint.r - 1) < 0.001 && abs(tint.g - 0.58) < 0.001 && abs(tint.b) < 0.001)
    }

    @Test func backupWithWideGamutColor_imports() throws {
        let (s, _) = makeSettings()
        s.bannerTint = BannerTint(Color(.displayP3, red: 0, green: 1, blue: 0))
        let (restored, _) = makeSettings()
        try restored.importData(try s.exportData())
        #expect(restored.bannerTint == s.bannerTint)
    }

    @Test func strengthSurvivesEncoding() throws {
        let tint = BannerTint(r: 0.1, g: 0.2, b: 0.3, strength: 0.4)
        let decoded = try JSONDecoder().decode(BannerTint.self, from: try JSONEncoder().encode(tint))
        #expect(decoded == tint)
    }

    @Test func pickedColor_isPaintedAtFullStrength() {
        let (s, _) = makeSettings()
        s.bannerColor = Color(red: 1, green: 0.8, blue: 0)
        #expect(alpha(s.effectiveBannerColor(for: nil)) == 1)
    }

    @Test func strength_persistsAndSurvivesANewColor() {
        let (s, ud) = makeSettings()
        s.bannerColor = Color(red: 0, green: 0.48, blue: 1)
        s.bannerTint?.strength = 0.5
        s.bannerColor = Color(red: 1, green: 0.23, blue: 0.19)
        #expect(s.bannerTint?.strength == 0.5)
        let reloaded = AppSettings(defaults: ud, knownAppsFileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).json"))
        #expect(reloaded.bannerTint?.strength == 0.5)
        #expect(abs((alpha(reloaded.effectiveBannerColor(for: nil)) ?? 0) - 0.5) < 0.01)
    }

    @Test func presetSwatch_startsGlassy_customPicker_startsExact() {
        let red = SettingsColors.presets[0].1, blue = SettingsColors.presets[5].1
        #expect(SettingsColors.background(red, preset: true, previous: nil).strength == BannerTint.presetStrength)
        #expect(BannerTint.presetStrength < 1)
        let custom = Color(red: 0.4, green: 0.1, blue: 0.3)
        #expect(SettingsColors.background(custom, preset: false, previous: nil).strength == 1)

        // Switching kind starts over.
        let glassyRed = SettingsColors.background(red, preset: true, previous: nil)
        #expect(SettingsColors.background(custom, preset: false, previous: glassyRed).strength == 1)
        let exactCustom = BannerTint(custom, strength: 1)
        #expect(SettingsColors.background(blue, preset: true, previous: exactCustom).strength == BannerTint.presetStrength)
    }

    @Test func strengthYouChose_staysWithinTheSameKindOfPick() {
        let red = SettingsColors.presets[0].1, blue = SettingsColors.presets[5].1
        let tunedRed = BannerTint(red, strength: 0.85)
        #expect(SettingsColors.background(blue, preset: true, previous: tunedRed).strength == 0.85)
        let tunedCustom = BannerTint(Color(red: 0.4, green: 0.1, blue: 0.3), strength: 0.45)
        #expect(SettingsColors.background(Color(red: 0.5, green: 0.1, blue: 0.3), preset: false,
                                          previous: tunedCustom).strength == 0.45)
    }

    @Test func clearingTheColor_resetsStrength() {
        let (s, _) = makeSettings()
        s.bannerTint = BannerTint(r: 0, g: 0, b: 1, strength: 0.3)
        s.clearBannerColor()
        s.bannerColor = Color(red: 0, green: 0, blue: 1)
        #expect(s.bannerTint?.strength == 1)
    }

    @Test func groupTint_usesItsOwnStrength() {
        let (s, _) = makeSettings()
        s.bannerTint = BannerTint(r: 0, g: 0, b: 1, strength: 0.9)
        let id = s.addGroup(name: "Work")
        s.appGroups[0].bannerTint = BannerTint(r: 1, g: 0, b: 0, strength: 0.4)
        #expect(abs((alpha(s.effectiveBannerColor(forGroupID: id)) ?? 0) - 0.4) < 0.01)
    }

    @Test func backupWithStrengthOutOfRange_isRefused() throws {
        let (s, _) = makeSettings()
        s.bannerTint = BannerTint(r: 0, g: 0, b: 1)
        var backup = try #require(try JSONSerialization.jsonObject(with: try s.exportData()) as? [String: Any])
        backup["bannerTint"] = ["r": 0, "g": 0, "b": 1, "strength": 3]
        let data = try JSONSerialization.data(withJSONObject: backup)
        #expect(throws: (any Error).self) { try s.importData(data) }
    }

    // MARK: Text contrast

    @Test func lightTint_getsDarkText() {
        #expect(TintContrast.scheme(on: Color(red: 1, green: 0.8, blue: 0), over: .dark) == .light)
    }

    @Test func darkTint_getsLightText() {
        #expect(TintContrast.scheme(on: Color(red: 0.05, green: 0.1, blue: 0.3), over: .light) == .dark)
    }

    @Test func faintTint_followsTheGlass() {
        let faintYellow = Color(red: 1, green: 0.8, blue: 0).opacity(0.2)
        #expect(TintContrast.scheme(on: faintYellow, over: .dark) == .dark)
        #expect(TintContrast.scheme(on: faintYellow, over: .light) == .light)
    }

    @Test func noTint_leavesTheSystemLook() {
        #expect(TintContrast.scheme(on: .clear, over: .dark) == nil)
    }
}
