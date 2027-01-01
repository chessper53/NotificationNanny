import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
package final class AppSettings: ObservableObject {
    private let defaults: UserDefaults

    private enum Key {
        static let isEnabled            = "isEnabled"
        static let placements           = "placementsByDisplayID"
        static let autoDismiss          = "autoDismissSeconds"
        static let targetDisplay        = "targetDisplayID"
        static let targetDisplayUUID    = "targetDisplayUUID"
        static let presets              = "presets"
        static let appGroups            = "appGroups"
        static let soundGroups          = "soundGroups"
        static let allAppsSound         = "allAppsSound"
        static let allAppsSoundVolume   = "allAppsSoundVolume"
        static let knownApps            = "knownAppNames"
        static let pauseWhileStreaming  = "pauseWhileStreaming"
        static let avoidNCPanel         = "avoidNCPanel"
        static let customNotificationCenter = "customNotificationCenter"
        static let customNotificationCenterWidgets = "customNotificationCenterWidgets"
        static let customNotificationCenterCover = "customNotificationCenterCover"
        static let customNotificationCenterAppFilter = "customNotificationCenterAppFilter"
        static let customNotificationCenterAnimation = "customNotificationCenterAnimation"
        static let customNotificationCenterScale = "customNotificationCenterScale"
        static let customNotificationCenterSide = "customNotificationCenterSide"
        static let customNotificationCenterDisplayID = "customNotificationCenterDisplayID"
        static let customNotificationCenterTopOffset = "customNotificationCenterTopOffset"
        static let customNotificationCenterXOffset = "customNotificationCenterXOffset"
        static let customNotificationCenterOwnBackground = "customNotificationCenterOwnBackground"
        static let customNotificationCenterTint = "customNotificationCenterTint"
        static let customNotificationCenterOwnText = "customNotificationCenterOwnText"
        static let customNotificationCenterTextTint = "customNotificationCenterTextTint"
        static let protectDesktopWidgets = "protectDesktopWidgets"
        static let followActiveScreen   = "followActiveScreen"
        static let bannerScale          = "bannerScale"
        static let holdWhileAsleep      = "holdWhileAsleep"
        static let bannerColorR         = "bannerColorR"
        static let bannerColorG         = "bannerColorG"
        static let bannerColorB         = "bannerColorB"
        static let hasBannerColor       = "hasBannerColor"
        static let bannerColorStrength  = "bannerColorStrength"
        static let bannerTextColorR     = "bannerTextColorR"
        static let bannerTextColorG     = "bannerTextColorG"
        static let bannerTextColorB     = "bannerTextColorB"
        static let hasBannerTextColor   = "hasBannerTextColor"
        static let bannerAnimation      = "bannerAnimation"
        static let hideMenuBarIcon      = "hideMenuBarIcon"
        static let snoozedUntil         = "snoozedUntil"
        static let redactBannerContent  = "redactBannerContent"
        static let newestBannerAtBottom = "newestBannerAtBottom"
        static let settingsAppearance   = "settingsAppearance"
        static let pruneOldNotifications = "pruneOldNotifications"
        static let selfCheckAfterUpdates = "selfCheckAfterUpdates"
    }

    private static let defaultKnownAppsFileURL: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("NotificationNanny", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("known_apps.json")
    }()

    private let knownAppsFileURL: URL

    @Published package var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Key.isEnabled) }
    }

    @Published package private(set) var snoozedUntil: Date? {
        didSet {
            if let d = snoozedUntil { defaults.set(d, forKey: Key.snoozedUntil) }
            else { defaults.removeObject(forKey: Key.snoozedUntil) }
        }
    }

    private var snoozeGeneration = 0

    package var isSnoozed: Bool {
        guard let until = snoozedUntil else { return false }
        return until > Date()
    }

    package var isActive: Bool { isEnabled && !isSnoozed }

    package func snooze(minutes: Int) {
        snoozedUntil = Date().addingTimeInterval(Double(minutes) * 60)
        scheduleSnoozeExpiry()
    }

    package func endSnooze() {
        snoozeGeneration &+= 1
        if snoozedUntil != nil { snoozedUntil = nil }
    }

    private func scheduleSnoozeExpiry() {
        snoozeGeneration &+= 1
        let gen = snoozeGeneration
        guard let until = snoozedUntil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, until.timeIntervalSinceNow)) { [weak self] in
            guard let self, self.snoozeGeneration == gen else { return }
            self.endSnooze()
        }
    }

    @Published package var pauseWhileStreaming: Bool {
        didSet { defaults.set(pauseWhileStreaming, forKey: Key.pauseWhileStreaming) }
    }

    /// Keep the native panel on its chosen screen when true; otherwise follow the banner screen.
    @Published package var avoidNCPanel: Bool {
        didSet { defaults.set(avoidNCPanel, forKey: Key.avoidNCPanel) }
    }

    /// Replace the parked native panel with a mirrored custom list.
    @Published package var customNotificationCenter: Bool {
        didSet { defaults.set(customNotificationCenter, forKey: Key.customNotificationCenter) }
    }

    /// Include native widget captures; disabled by default because Screen Recording is required.
    @Published package var customNotificationCenterWidgets: Bool {
        didSet { defaults.set(customNotificationCenterWidgets, forKey: Key.customNotificationCenterWidgets) }
    }

    /// Cover the native panel with a screen picture while it opens; off by default because
    /// Screen Recording is required and parking alone is usually enough.
    @Published package var customNotificationCenterCover: Bool {
        didSet { defaults.set(customNotificationCenterCover, forKey: Key.customNotificationCenterCover) }
    }

    @Published package var customNotificationCenterAppFilter: Bool {
        didSet { defaults.set(customNotificationCenterAppFilter, forKey: Key.customNotificationCenterAppFilter) }
    }

    /// Panel transition; the default slides in from the right like the native panel.
    @Published package var customNotificationCenterAnimation: BannerAnimation {
        didSet { defaults.set(customNotificationCenterAnimation.rawValue, forKey: Key.customNotificationCenterAnimation) }
    }

    /// How large the custom Notification Center is drawn, 1 being the system's size.
    @Published package var customNotificationCenterScale: Double {
        didSet { defaults.set(customNotificationCenterScale, forKey: Key.customNotificationCenterScale) }
    }

    @Published package var customNotificationCenterSide: NCPanelSide {
        didSet { defaults.set(customNotificationCenterSide.rawValue, forKey: Key.customNotificationCenterSide) }
    }

    /// The display it opens on; 0 for the one whose clock was clicked, as macOS does.
    @Published package var customNotificationCenterDisplayID: CGDirectDisplayID {
        didSet { defaults.set(Int(customNotificationCenterDisplayID), forKey: Key.customNotificationCenterDisplayID) }
    }

    /// How much lower than the system's it starts, in points.
    @Published package var customNotificationCenterTopOffset: Double {
        didSet { defaults.set(customNotificationCenterTopOffset, forKey: Key.customNotificationCenterTopOffset) }
    }

    /// Horizontal offset in points, positive to the right; missing saved values default to zero.
    @Published package var customNotificationCenterXOffset: Double {
        didSet { defaults.set(customNotificationCenterXOffset, forKey: Key.customNotificationCenterXOffset) }
    }

    /// Use the panel's tint when true, otherwise inherit banner backgrounds. Nil tint uses the
    /// system look.
    @Published package var customNotificationCenterOwnBackground: Bool {
        didSet { defaults.set(customNotificationCenterOwnBackground, forKey: Key.customNotificationCenterOwnBackground) }
    }
    @Published package var customNotificationCenterTint: BannerTint? {
        didSet { Self.store(customNotificationCenterTint, Key.customNotificationCenterTint, in: defaults) }
    }

    /// Use the panel's text tint when true, otherwise inherit banner text colors.
    @Published package var customNotificationCenterOwnText: Bool {
        didSet { defaults.set(customNotificationCenterOwnText, forKey: Key.customNotificationCenterOwnText) }
    }
    @Published package var customNotificationCenterTextTint: BannerTint? {
        didSet { Self.store(customNotificationCenterTextTint, Key.customNotificationCenterTextTint, in: defaults) }
    }

    private static func store(_ tint: BannerTint?, _ key: String, in defaults: UserDefaults) {
        if let tint, let data = try? JSONEncoder().encode(tint) { defaults.set(data, forKey: key) }
        else { defaults.removeObject(forKey: key) }
    }

    private static func loadTint(_ key: String, from defaults: UserDefaults) -> BannerTint? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(BannerTint.self, from: $0) }
    }


    @Published package var protectDesktopWidgets: Bool {
        didSet { defaults.set(protectDesktopWidgets, forKey: Key.protectDesktopWidgets) }
    }

    @Published package var followActiveScreen: Bool {
        didSet { defaults.set(followActiveScreen, forKey: Key.followActiveScreen) }
    }

    @Published package var holdWhileAsleep: Bool {
        didSet { defaults.set(holdWhileAsleep, forKey: Key.holdWhileAsleep) }
    }

    /// Reverse custom pile order to put the newest banner at the bottom; native order cannot
    /// change.
    @Published package var newestBannerAtBottom: Bool {
        didSet { defaults.set(newestBannerAtBottom, forKey: Key.newestBannerAtBottom) }
    }

    /// Blur title and body while retaining a visible arrival signal; requires custom rendering.
    @Published package var redactBannerContent: Bool {
        didSet { defaults.set(redactBannerContent, forKey: Key.redactBannerContent) }
    }

    @Published package var pruneOldNotifications: Bool {
        didSet { defaults.set(pruneOldNotifications, forKey: Key.pruneOldNotifications) }
    }

    /// Whether the self check runs by itself after a macOS update. Off by default: it shows a
    /// test banner nobody asked for.
    @Published package var selfCheckAfterUpdates: Bool {
        didSet { defaults.set(selfCheckAfterUpdates, forKey: Key.selfCheckAfterUpdates) }
    }

    @Published package var autoDismissSeconds: Double {
        didSet { defaults.set(autoDismissSeconds, forKey: Key.autoDismiss) }
    }

    @Published package var bannerScale: Double {
        didSet { defaults.set(bannerScale, forKey: Key.bannerScale) }
    }

    @Published private var bannerColorR: Double { didSet { defaults.set(bannerColorR, forKey: Key.bannerColorR) } }
    @Published private var bannerColorG: Double { didSet { defaults.set(bannerColorG, forKey: Key.bannerColorG) } }
    @Published private var bannerColorB: Double { didSet { defaults.set(bannerColorB, forKey: Key.bannerColorB) } }
    @Published package private(set) var hasBannerColor: Bool { didSet { defaults.set(hasBannerColor, forKey: Key.hasBannerColor) } }
    @Published private var bannerColorStrength: Double { didSet { defaults.set(bannerColorStrength, forKey: Key.bannerColorStrength) } }

    @Published private var bannerTextColorR: Double { didSet { defaults.set(bannerTextColorR, forKey: Key.bannerTextColorR) } }
    @Published private var bannerTextColorG: Double { didSet { defaults.set(bannerTextColorG, forKey: Key.bannerTextColorG) } }
    @Published private var bannerTextColorB: Double { didSet { defaults.set(bannerTextColorB, forKey: Key.bannerTextColorB) } }
    @Published package private(set) var hasBannerTextColor: Bool { didSet { defaults.set(hasBannerTextColor, forKey: Key.hasBannerTextColor) } }

    @Published package var bannerAnimation: BannerAnimation {
        didSet { defaults.set(bannerAnimation.rawValue, forKey: Key.bannerAnimation) }
    }

    @Published package var hideMenuBarIcon: Bool {
        didSet { defaults.set(hideMenuBarIcon, forKey: Key.hideMenuBarIcon) }
    }

    /// Window appearance belongs in backups but not notification presets.
    @Published package var settingsAppearance: SettingsAppearance {
        didSet { defaults.set(settingsAppearance.rawValue, forKey: Key.settingsAppearance) }
    }

    package var bannerColor: Color {
        get { BannerTint.color(r: bannerColorR, g: bannerColorG, b: bannerColorB) }
        set {
            let t = BannerTint(newValue)
            bannerColorR = t.r
            bannerColorG = t.g
            bannerColorB = t.b
            hasBannerColor = true
        }
    }

    package var bannerTint: BannerTint? {
        get {
            hasBannerColor
                ? BannerTint(r: bannerColorR, g: bannerColorG, b: bannerColorB, strength: bannerColorStrength)
                : nil
        }
        set {
            if let t = newValue {
                bannerColorR = t.r; bannerColorG = t.g; bannerColorB = t.b; bannerColorStrength = t.strength
                hasBannerColor = true
            } else {
                bannerColorR = 0; bannerColorG = 0; bannerColorB = 0; bannerColorStrength = 1
                hasBannerColor = false
            }
        }
    }

    package func clearBannerColor() { bannerTint = nil }

    package var bannerTextTint: BannerTint? {
        get {
            hasBannerTextColor
                ? BannerTint(r: bannerTextColorR, g: bannerTextColorG, b: bannerTextColorB)
                : nil
        }
        set {
            if let tint = newValue {
                bannerTextColorR = tint.r
                bannerTextColorG = tint.g
                bannerTextColorB = tint.b
                hasBannerTextColor = true
            } else {
                bannerTextColorR = 0
                bannerTextColorG = 0
                bannerTextColorB = 0
                hasBannerTextColor = false
            }
        }
    }

    package var effectiveBannerTextColor: Color? { bannerTextTint?.color }

    package func clearBannerTextColor() { bannerTextTint = nil }

    package func effectiveBannerColor(for appName: String?) -> Color {
        effectiveBannerColorImpl(groupTint: appName.flatMap { group(for: $0) }?.bannerTint)
    }

    package func groupTint(for appName: String) -> Color? {
        group(for: appName)?.bannerTint?.color
    }

    package func effectiveBannerColor(forGroupID groupID: UUID?) -> Color {
        effectiveBannerColorImpl(groupTint: groupID.flatMap { group(by: $0) }?.bannerTint)
    }

    private func effectiveBannerColorImpl(groupTint: BannerTint?) -> Color {
        (groupTint ?? bannerTint)?.background ?? .clear
    }

    @Published package var targetDisplayID: CGDirectDisplayID {
        didSet {
            defaults.set(Int(targetDisplayID), forKey: Key.targetDisplay)
            if let key = Self.stableKey(forDisplayID: targetDisplayID) {
                defaults.set(key, forKey: Key.targetDisplayUUID)
            } else {
                defaults.removeObject(forKey: Key.targetDisplayUUID)
            }
        }
    }

    package func resolvedTargetScreen() -> NSScreen? {
        Self.resolveScreen(displayID: targetDisplayID, stableKey: defaults.string(forKey: Key.targetDisplayUUID))
    }

    package func resolvedTargetScreen(for appName: String?) -> NSScreen? {
        guard let appName, let g = group(for: appName) else { return nil }
        return Self.resolveScreen(displayID: g.targetDisplayID, stableKey: g.targetDisplayUUID)
    }

    package func resolvedTargetScreen(forGroupID groupID: UUID?) -> NSScreen? {
        guard let groupID, let g = group(by: groupID) else { return nil }
        return Self.resolveScreen(displayID: g.targetDisplayID, stableKey: g.targetDisplayUUID)
    }

    private static func stableKey(forDisplayID id: CGDirectDisplayID) -> String? {
        guard id != 0 else { return nil }
        return NSScreen.screens.first(where: { $0.displayID == id })?.stableDisplayKey
    }

    /// A stored display ID, or none when the value can't be one: a negative or oversized number
    /// would otherwise stop the app at launch.
    static func displayID(_ stored: Int) -> CGDirectDisplayID {
        CGDirectDisplayID(exactly: stored) ?? 0
    }

    /// A display known by its stable key is only that display: while it is unplugged another one
    /// can be given its numeric ID, and banners must not follow the number there. Only settings
    /// from before stable keys go by the number.
    static func resolveScreen(displayID: CGDirectDisplayID, stableKey: String?,
                              screens: [NSScreen] = NSScreen.screens) -> NSScreen? {
        guard displayID != 0 else { return nil }
        if let stableKey { return screens.first { $0.stableDisplayKey == stableKey } }
        return screens.first { $0.displayID == displayID }
    }

    func setGroupTargetDisplay(_ displayID: CGDirectDisplayID, forGroupID groupID: UUID) {
        guard let i = appGroups.firstIndex(where: { $0.id == groupID }) else { return }
        var group = appGroups[i]
        group.targetDisplayID = displayID
        group.targetDisplayUUID = Self.stableKey(forDisplayID: displayID)
        appGroups[i] = group
    }

    // Debounce collection writes during dragging; flushPendingSaves commits pending edits before
    // exit.
    @Published private var placements: [String: ScreenPlacement] {
        didSet { placementsSaver.schedule { [weak self] in self?.savePlacements() } }
    }

    @Published var presets: [Preset] {
        didSet { savePresets() }
    }

    @Published var appGroups: [AppGroup] {
        didSet { appGroupsSaver.schedule { [weak self] in self?.saveAppGroups() } }
    }

    @Published package var soundGroups: [SoundGroup] {
        didSet { soundGroupsSaver.schedule { [weak self] in self?.saveSoundGroups() } }
    }

    /// Fallback sound for apps following All apps; nil leaves sound playback to macOS.
    @Published package var allAppsSound: String? {
        didSet {
            if let allAppsSound { defaults.set(allAppsSound, forKey: Key.allAppsSound) }
            else { defaults.removeObject(forKey: Key.allAppsSound) }
        }
    }

    @Published package var allAppsSoundVolume: Double {
        didSet { defaults.set(allAppsSoundVolume, forKey: Key.allAppsSoundVolume) }
    }

    private let placementsSaver = SaveCoalescer()
    private let appGroupsSaver  = SaveCoalescer()
    private let soundGroupsSaver = SaveCoalescer()

    /// Collapses a burst of writes into one, `delay` after the last of them.
    @MainActor
    fileprivate final class SaveCoalescer {
        private var pending: (() -> Void)?
        private var workItem: DispatchWorkItem?
        private let delay: TimeInterval

        init(delay: TimeInterval = 0.25) { self.delay = delay }

        func schedule(_ save: @escaping () -> Void) {
            pending = save
            workItem?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.fire() }
            workItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }

        /// Keep the closure separately: performing a cancelled DispatchWorkItem does nothing.
        func flush() {
            workItem?.cancel()
            fire()
        }

        private func fire() {
            let save = pending
            pending = nil
            workItem = nil
            save?()
        }
    }

    /// Flush before exit and after applying a preset, import, or reset.
    package func flushPendingSaves() {
        placementsSaver.flush()
        appGroupsSaver.flush()
        soundGroupsSaver.flush()
    }

    @Published private(set) var knownAppNames: [String] {
        didSet { saveKnownApps() }
    }

    package init(defaults: UserDefaults = .standard, knownAppsFileURL: URL? = nil) {
        self.defaults           = defaults
        self.knownAppsFileURL   = knownAppsFileURL ?? Self.defaultKnownAppsFileURL
        self.isEnabled             = (defaults.object(forKey: Key.isEnabled) as? Bool) ?? true
        if let d = defaults.object(forKey: Key.snoozedUntil) as? Date, d > Date() {
            self.snoozedUntil = d
        } else {
            self.snoozedUntil = nil
        }
        self.pauseWhileStreaming    = (defaults.object(forKey: Key.pauseWhileStreaming) as? Bool) ?? false
        // Pause during Focus is gone: it needed Full Disk Access to tell whether a Focus is on.
        defaults.removeObject(forKey: "pauseDuringFocus")
        self.avoidNCPanel           = (defaults.object(forKey: Key.avoidNCPanel) as? Bool) ?? true
        self.customNotificationCenter = (defaults.object(forKey: Key.customNotificationCenter) as? Bool) ?? false
        self.customNotificationCenterWidgets = (defaults.object(forKey: Key.customNotificationCenterWidgets) as? Bool) ?? false
        self.customNotificationCenterCover = (defaults.object(forKey: Key.customNotificationCenterCover) as? Bool) ?? false
        self.customNotificationCenterAppFilter = (defaults.object(forKey: Key.customNotificationCenterAppFilter) as? Bool) ?? false
        self.customNotificationCenterAnimation = defaults.string(forKey: Key.customNotificationCenterAnimation)
            .flatMap(BannerAnimation.init(rawValue:)) ?? .default
        self.customNotificationCenterScale = (defaults.object(forKey: Key.customNotificationCenterScale) as? Double) ?? 1
        self.customNotificationCenterSide = defaults.string(forKey: Key.customNotificationCenterSide)
            .flatMap(NCPanelSide.init(rawValue:)) ?? .right
        self.customNotificationCenterDisplayID = Self.displayID(defaults.integer(forKey: Key.customNotificationCenterDisplayID))
        self.customNotificationCenterTopOffset = defaults.double(forKey: Key.customNotificationCenterTopOffset)
        self.customNotificationCenterXOffset = defaults.double(forKey: Key.customNotificationCenterXOffset)
        self.customNotificationCenterOwnBackground = defaults.bool(forKey: Key.customNotificationCenterOwnBackground)
        self.customNotificationCenterTint = Self.loadTint(Key.customNotificationCenterTint, from: defaults)
        self.customNotificationCenterOwnText = defaults.bool(forKey: Key.customNotificationCenterOwnText)
        self.customNotificationCenterTextTint = Self.loadTint(Key.customNotificationCenterTextTint, from: defaults)
        self.protectDesktopWidgets = (defaults.object(forKey: Key.protectDesktopWidgets) as? Bool) ?? true
        self.followActiveScreen    = (defaults.object(forKey: Key.followActiveScreen) as? Bool) ?? false
        self.holdWhileAsleep       = (defaults.object(forKey: Key.holdWhileAsleep) as? Bool) ?? false
        self.redactBannerContent  = (defaults.object(forKey: Key.redactBannerContent) as? Bool) ?? false
        self.pruneOldNotifications = (defaults.object(forKey: Key.pruneOldNotifications) as? Bool) ?? false
        self.selfCheckAfterUpdates = (defaults.object(forKey: Key.selfCheckAfterUpdates) as? Bool) ?? false
        self.newestBannerAtBottom = (defaults.object(forKey: Key.newestBannerAtBottom) as? Bool) ?? false
        self.autoDismissSeconds    = defaults.double(forKey: Key.autoDismiss)
        let storedScale = defaults.double(forKey: Key.bannerScale)
        self.bannerScale = storedScale == 0 ? 1.0 : storedScale
        self.bannerColorR = defaults.object(forKey: Key.bannerColorR) as? Double ?? 0.0
        self.bannerColorG = defaults.object(forKey: Key.bannerColorG) as? Double ?? 0.0
        self.bannerColorB = defaults.object(forKey: Key.bannerColorB) as? Double ?? 0.0
        let storedHasBannerColor = (defaults.object(forKey: Key.hasBannerColor) as? Bool) ?? false
        self.hasBannerColor = storedHasBannerColor
        // A color saved before strength existed keeps the look it had.
        self.bannerColorStrength = defaults.object(forKey: Key.bannerColorStrength) as? Double
            ?? (storedHasBannerColor ? BannerTint.legacyStrength : 1)
        self.bannerTextColorR = defaults.object(forKey: Key.bannerTextColorR) as? Double ?? 0.0
        self.bannerTextColorG = defaults.object(forKey: Key.bannerTextColorG) as? Double ?? 0.0
        self.bannerTextColorB = defaults.object(forKey: Key.bannerTextColorB) as? Double ?? 0.0
        self.hasBannerTextColor = (defaults.object(forKey: Key.hasBannerTextColor) as? Bool) ?? false
        if let raw = defaults.string(forKey: Key.bannerAnimation),
           let anim = BannerAnimation(rawValue: raw) {
            self.bannerAnimation = anim
        } else {
            self.bannerAnimation = .default
        }
        self.hideMenuBarIcon = (defaults.object(forKey: Key.hideMenuBarIcon) as? Bool) ?? false
        self.settingsAppearance = defaults.string(forKey: Key.settingsAppearance)
            .flatMap(SettingsAppearance.init(rawValue:)) ?? .system
        self.targetDisplayID    = Self.displayID(defaults.integer(forKey: Key.targetDisplay))

        if let data = defaults.data(forKey: Key.placements),
           let decoded = try? JSONDecoder().decode([String: ScreenPlacement].self, from: data) {
            self.placements = decoded
        } else {
            self.placements = [:]
        }

        if let data = defaults.data(forKey: Key.presets),
           let decoded = try? JSONDecoder().decode([Preset].self, from: data) {
            self.presets = decoded
        } else {
            self.presets = []
        }

        if let data = defaults.data(forKey: Key.appGroups),
           let decoded = try? JSONDecoder().decode([AppGroup].self, from: data) {
            self.appGroups = decoded
        } else {
            self.appGroups = []
        }

        if let data = defaults.data(forKey: Key.soundGroups),
           let decoded = try? JSONDecoder().decode([SoundGroup].self, from: data) {
            self.soundGroups = decoded
        } else {
            self.soundGroups = []
        }
        self.allAppsSound = defaults.string(forKey: Key.allAppsSound)
        self.allAppsSoundVolume = (defaults.object(forKey: Key.allAppsSoundVolume) as? Double) ?? 1

        if let data = try? Data(contentsOf: self.knownAppsFileURL),
           let names = try? JSONDecoder().decode([String].self, from: data) {
            self.knownAppNames = names
        } else if let stored = defaults.stringArray(forKey: Key.knownApps) {
            self.knownAppNames = stored
        } else {
            self.knownAppNames = []
        }

        if snoozedUntil != nil { scheduleSnoozeExpiry() }

        migrateLegacyPlacementKeys()
        backfillTargetDisplayUUID()
        backfillGroupTargetDisplayUUIDs()
    }

    /// Where a screen's default position is stored. With a display chosen, banners only go to that
    /// display, so its position is the one in use, also while it is unplugged and banners fall back
    /// to another screen. Otherwise each screen keeps its own.
    static func placementKeys(screenKey: String, screenID: CGDirectDisplayID,
                              targetID: CGDirectDisplayID, targetKey: String?) -> (stable: String, legacy: String) {
        guard targetID != 0 else { return (screenKey, String(screenID)) }
        return (targetKey ?? String(targetID), String(targetID))
    }

    private func placementKeys(for screen: NSScreen) -> (stable: String, legacy: String) {
        Self.placementKeys(screenKey: screen.stableDisplayKey, screenID: screen.displayID,
                           targetID: targetDisplayID, targetKey: defaults.string(forKey: Key.targetDisplayUUID))
    }

    func placement(for screen: NSScreen) -> ScreenPlacement {
        let keys = placementKeys(for: screen)
        return placements[keys.stable] ?? placements[keys.legacy] ?? .default
    }

    func setPlacement(_ placement: ScreenPlacement, for screen: NSScreen) {
        let keys = placementKeys(for: screen)
        var updated = placements
        updated[keys.stable] = placement
        updated.removeValue(forKey: keys.legacy)
        // Avoid publishing and repositioning when pointer motion leaves placement unchanged.
        guard updated != placements else { return }
        placements = updated
    }

    func placementBinding(for screen: NSScreen) -> Binding<ScreenPlacement> {
        Binding(
            get: { [weak self] in self?.placement(for: screen) ?? .default },
            set: { [weak self] in self?.setPlacement($0, for: screen) }
        )
    }

    /// The group an app's notifications use when their text is unknown: groups with keywords
    /// can't match then.
    func group(for appName: String) -> AppGroup? {
        GroupMatcher.group(in: appGroups, app: appName, text: nil)
    }

    package func groupID(forApp appName: String?, text: () -> NotificationText?) -> UUID? {
        GroupMatcher.group(in: appGroups, app: appName, text: text)?.id
    }

    package func hidesBanners(forGroupID groupID: UUID?) -> Bool {
        groupID.flatMap { group(by: $0) }?.hidesItsBanners == true
    }

    package var hidesAnyBanners: Bool { appGroups.contains(where: \.hidesItsBanners) }

    func group(by id: UUID) -> AppGroup? {
        appGroups.first { $0.id == id }
    }

    package func placement(for appName: String?, screen: NSScreen) -> ScreenPlacement {
        if let appName, let g = group(for: appName) { return g.placement }
        return placement(for: screen)
    }

    package func placement(forGroupID groupID: UUID?, screen: NSScreen) -> ScreenPlacement {
        if let groupID, let g = group(by: groupID) { return g.placement }
        return placement(for: screen)
    }

    package func targetDisplay(for appName: String?) -> CGDirectDisplayID {
        if let appName, let g = group(for: appName) { return g.targetDisplayID }
        return 0
    }

    package func targetDisplay(forGroupID groupID: UUID?) -> CGDirectDisplayID {
        if let groupID, let g = group(by: groupID) { return g.targetDisplayID }
        return 0
    }

    func placementBinding(for groupID: UUID) -> Binding<ScreenPlacement> {
        Binding(
            get: { [weak self] in self?.group(by: groupID)?.placement ?? .default },
            set: { [weak self] newVal in
                guard let self, let i = self.appGroups.firstIndex(where: { $0.id == groupID }) else { return }
                self.appGroups[i].placement = newVal
            }
        )
    }

    @discardableResult
    func addGroup(name: String) -> UUID {
        let g = AppGroup(name: name)
        appGroups.append(g)
        return g.id
    }

    func deleteGroup(_ id: UUID) {
        appGroups.removeAll { $0.id == id }
    }

    func renameGroup(_ id: UUID, to name: String) {
        guard let i = appGroups.firstIndex(where: { $0.id == id }) else { return }
        appGroups[i].name = name
    }

    /// Move membership atomically: assign one updated array so observers never see an intermediate
    /// group state.
    func addApp(_ appName: String, toGroup groupID: UUID) {
        guard appGroups.contains(where: { $0.id == groupID }) else { return }
        var updated = appGroups
        if let target = updated.first(where: { $0.id == groupID }) {
            let leaving = Set(GroupMatcher.groupsReleasing(appName, joining: target, from: updated))
            for i in updated.indices where leaving.contains(updated[i].id) {
                updated[i].appNames.removeAll { $0 == appName }
            }
        }
        if let i = updated.firstIndex(where: { $0.id == groupID }), !updated[i].appNames.contains(appName) {
            updated[i].appNames.append(appName)
            updated[i].appNames.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        appGroups = updated
    }

    /// Keeps each app in one group matched by app alone; see `GroupMatcher.appsReleased`.
    func setKeywords(_ keywords: [String]?, forGroup groupID: UUID) {
        guard let i = appGroups.firstIndex(where: { $0.id == groupID }) else { return }
        var updated = appGroups
        let released = Set(GroupMatcher.appsReleased(by: updated[i], settingKeywords: keywords, in: updated))
        updated[i].keywords = keywords
        updated[i].appNames.removeAll { released.contains($0) }
        guard updated != appGroups else { return }
        appGroups = updated
    }

    func removeApp(_ appName: String, fromGroup groupID: UUID) {
        guard let i = appGroups.firstIndex(where: { $0.id == groupID }),
              appGroups[i].appNames.contains(appName) else { return }
        var updated = appGroups
        updated[i].appNames.removeAll { $0 == appName }
        appGroups = updated
    }

    // MARK: Sound groups

    /// The sound group an app's notifications use when their text is unknown.
    package func soundGroup(for appName: String) -> SoundGroup? {
        GroupMatcher.group(in: soundGroups, app: appName, text: nil)
    }

    package func notificationSound(for appName: String) -> (sound: String, volume: Double)? {
        notificationSound(forApp: appName, text: { nil })
    }

    /// Resolve the notification's group sound and volume, falling back to All apps when
    /// inherited.
    package func notificationSound(forApp appName: String,
                                   text: () -> NotificationText?) -> (sound: String, volume: Double)? {
        guard let group = GroupMatcher.group(in: soundGroups, app: appName, text: text) else {
            return allAppsSound.map { ($0, allAppsSoundVolume) }
        }
        switch group.sound {
        case nil: return allAppsSound.map { ($0, allAppsSoundVolume) }
        case .macOS: return nil
        case .sound(let name): return (name, group.volume)
        }
    }

    /// Skip sound discovery when no custom sound can play.
    package var playsAnySound: Bool {
        allAppsSound != nil || soundGroups.contains { $0.sound?.soundName != nil }
    }

    func soundGroup(by id: UUID) -> SoundGroup? {
        soundGroups.first { $0.id == id }
    }

    @discardableResult
    func addSoundGroup(name: String) -> UUID {
        let g = SoundGroup(name: name)
        soundGroups.append(g)
        return g.id
    }

    func deleteSoundGroup(_ id: UUID) {
        soundGroups.removeAll { $0.id == id }
    }

    /// One assignment per edit, as `addApp(_:toGroup:)` does for exception groups.
    func updateSoundGroup(_ id: UUID, _ mutate: (inout SoundGroup) -> Void) {
        guard let i = soundGroups.firstIndex(where: { $0.id == id }) else { return }
        var updated = soundGroups
        mutate(&updated[i])
        guard updated != soundGroups else { return }
        soundGroups = updated
    }

    /// Moves the app here: a notification plays one sound, so membership is exclusive.
    func addApp(_ appName: String, toSoundGroup groupID: UUID) {
        guard soundGroups.contains(where: { $0.id == groupID }) else { return }
        var updated = soundGroups
        if let target = updated.first(where: { $0.id == groupID }) {
            let leaving = Set(GroupMatcher.groupsReleasing(appName, joining: target, from: updated))
            for i in updated.indices where leaving.contains(updated[i].id) {
                updated[i].appNames.removeAll { $0 == appName }
            }
        }
        if let i = updated.firstIndex(where: { $0.id == groupID }), !updated[i].appNames.contains(appName) {
            updated[i].appNames.append(appName)
            updated[i].appNames.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        soundGroups = updated
    }

    /// Keeps each app in one sound group matched by app alone; see `GroupMatcher.appsReleased`.
    func setKeywords(_ keywords: [String]?, forSoundGroup groupID: UUID) {
        let released = soundGroup(by: groupID).map {
            Set(GroupMatcher.appsReleased(by: $0, settingKeywords: keywords, in: soundGroups))
        } ?? []
        updateSoundGroup(groupID) { group in
            group.keywords = keywords
            group.appNames.removeAll { released.contains($0) }
        }
    }

    func removeApp(_ appName: String, fromSoundGroup groupID: UUID) {
        updateSoundGroup(groupID) { $0.appNames.removeAll { $0 == appName } }
    }

    package func effectiveBannerScale(for appName: String?) -> Double {
        appName.flatMap { group(for: $0) }?.bannerScale ?? bannerScale
    }

    package func effectiveBannerScale(forGroupID groupID: UUID?) -> Double {
        groupID.flatMap { group(by: $0) }?.bannerScale ?? bannerScale
    }

    package func effectiveBannerMode(for appName: String?) -> BannerMode? {
        appName.flatMap { group(for: $0) }?.bannerMode
    }

    package func effectiveBannerMode(forGroupID groupID: UUID?) -> BannerMode? {
        groupID.flatMap { group(by: $0) }?.bannerMode
    }

    package func effectiveBannerAnimation(for appName: String?) -> BannerAnimation {
        appName.flatMap { group(for: $0) }?.bannerAnimation ?? bannerAnimation
    }

    package func effectiveBannerAnimation(forGroupID groupID: UUID?) -> BannerAnimation {
        groupID.flatMap { group(by: $0) }?.bannerAnimation ?? bannerAnimation
    }

    package func effectiveBannerRedaction(for appName: String?) -> Bool {
        effectiveBannerRedaction(for: appName.flatMap { group(for: $0) })
    }

    package func effectiveBannerRedaction(forGroupID groupID: UUID?) -> Bool {
        effectiveBannerRedaction(for: groupID.flatMap { group(by: $0) })
    }

    private func effectiveBannerRedaction(for group: AppGroup?) -> Bool {
        switch group?.bannerRedaction {
        case .blur: return true
        case .clear: return false
        case nil: return redactBannerContent
        }
    }

    package func shouldUseCustomBanner(for appName: String?) -> Bool {
        shouldUseCustomBannerImpl(
            mode: effectiveBannerMode(for: appName),
            scale: effectiveBannerScale(for: appName),
            animation: effectiveBannerAnimation(for: appName),
            redact: effectiveBannerRedaction(for: appName),
            resolvedGroup: appName.flatMap { group(for: $0) }
        )
    }

    package func shouldUseCustomBanner(forGroupID groupID: UUID?) -> Bool {
        shouldUseCustomBannerImpl(
            mode: effectiveBannerMode(forGroupID: groupID),
            scale: effectiveBannerScale(forGroupID: groupID),
            animation: effectiveBannerAnimation(forGroupID: groupID),
            redact: effectiveBannerRedaction(forGroupID: groupID),
            resolvedGroup: groupID.flatMap { group(by: $0) }
        )
    }

    private func shouldUseCustomBannerImpl(mode: BannerMode?, scale: Double,
                                           animation: BannerAnimation, redact: Bool,
                                           resolvedGroup: AppGroup?) -> Bool {
        switch mode {
        case .native: return false
        case .custom: return true
        case nil:
            if redact { return true }
            if abs(scale - 1.0) > 0.001 { return true }
            if animation != .default { return true }
            if hasBannerTextColor { return true }
            return resolvedGroup?.hasBannerColor ?? hasBannerColor
        }
    }

    package func recordAppName(_ name: String) {
        guard !name.isEmpty, !knownAppNames.contains(name) else { return }
        knownAppNames.append(name)
        knownAppNames.sort()
    }

    /// Version 2 added appearance and stable screen keys; version 3 includes all settings and known
    /// apps.
    /// Exclude transient snooze state and internal bookkeeping.
    static let currentExportSchemaVersion = 3

    struct SettingsExport: Codable {
        var schemaVersion: Int?
        var placements: [String: ScreenPlacement]
        var targetDisplayID: CGDirectDisplayID
        /// Prefer a stable screen key; version 1 stored only a numeric ID.
        var targetDisplayUUID: String?
        var autoDismissSeconds: Double
        var bannerScale: Double
        /// Version 1 omits these fields; import their defaults when absent.
        var bannerTint: BannerTint?
        var bannerTextTint: BannerTint?
        var bannerAnimation: BannerAnimation?
        var holdWhileAsleep: Bool?
        var pauseWhileStreaming: Bool
        /// Optional for older backups; missing values import as true.
        var avoidNCPanel: Bool?
        var customNotificationCenter: Bool?
        var customNotificationCenterWidgets: Bool?
        var customNotificationCenterCover: Bool?
        var customNotificationCenterAppFilter: Bool?
        var customNotificationCenterAnimation: BannerAnimation?
        var customNotificationCenterScale: Double?
        var customNotificationCenterSide: NCPanelSide?
        var customNotificationCenterDisplayID: CGDirectDisplayID?
        var customNotificationCenterTopOffset: Double?
        var customNotificationCenterXOffset: Double?
        var customNotificationCenterOwnBackground: Bool?
        var customNotificationCenterTint: BannerTint?
        var customNotificationCenterOwnText: Bool?
        var customNotificationCenterTextTint: BannerTint?
        var protectDesktopWidgets: Bool?
        var followActiveScreen: Bool?
        var redactBannerContent: Bool?
        var newestBannerAtBottom: Bool?
        /// Missing in older backups, which import it off: cleanup deletes notifications.
        var pruneOldNotifications: Bool?
        var selfCheckAfterUpdates: Bool?
        var appGroups: [AppGroup]
        /// Optional: backups from before sound groups import with none.
        var soundGroups: [SoundGroup]?
        var allAppsSound: String?
        var allAppsSoundVolume: Double?
        var presets: [Preset]
        /// Before schema version 3, absent values leave current settings unchanged.
        var isEnabled: Bool?
        var hideMenuBarIcon: Bool?
        var settingsAppearance: SettingsAppearance?
        /// Added to the apps this install has seen, never replacing them.
        var knownAppNames: [String]?
    }

    func exportData() throws -> Data {
        let export = SettingsExport(
            schemaVersion: Self.currentExportSchemaVersion,
            placements: placements,
            targetDisplayID: targetDisplayID,
            targetDisplayUUID: defaults.string(forKey: Key.targetDisplayUUID),
            autoDismissSeconds: autoDismissSeconds,
            bannerScale: bannerScale,
            bannerTint: bannerTint,
            bannerTextTint: bannerTextTint,
            bannerAnimation: bannerAnimation,
            holdWhileAsleep: holdWhileAsleep,
            pauseWhileStreaming: pauseWhileStreaming,
            avoidNCPanel: avoidNCPanel,
            customNotificationCenter: customNotificationCenter,
            customNotificationCenterWidgets: customNotificationCenterWidgets,
            customNotificationCenterCover: customNotificationCenterCover,
            customNotificationCenterAppFilter: customNotificationCenterAppFilter,
            customNotificationCenterAnimation: customNotificationCenterAnimation,
            customNotificationCenterScale: customNotificationCenterScale,
            customNotificationCenterSide: customNotificationCenterSide,
            customNotificationCenterDisplayID: customNotificationCenterDisplayID,
            customNotificationCenterTopOffset: customNotificationCenterTopOffset,
            customNotificationCenterXOffset: customNotificationCenterXOffset,
            customNotificationCenterOwnBackground: customNotificationCenterOwnBackground,
            customNotificationCenterTint: customNotificationCenterTint,
            customNotificationCenterOwnText: customNotificationCenterOwnText,
            customNotificationCenterTextTint: customNotificationCenterTextTint,
            protectDesktopWidgets: protectDesktopWidgets,
            followActiveScreen: followActiveScreen,
            redactBannerContent: redactBannerContent,
            newestBannerAtBottom: newestBannerAtBottom,
            pruneOldNotifications: pruneOldNotifications,
            selfCheckAfterUpdates: selfCheckAfterUpdates,
            appGroups: appGroups,
            soundGroups: soundGroups,
            allAppsSound: allAppsSound,
            allAppsSoundVolume: allAppsSoundVolume,
            presets: presets,
            isEnabled: isEnabled,
            hideMenuBarIcon: hideMenuBarIcon,
            settingsAppearance: settingsAppearance,
            knownAppNames: knownAppNames
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(export)
    }

    /// Import failures leave settings unchanged.
    package enum BackupError: Error, Equatable {
        case notABackup
        case newerVersion
        /// Invalid setting name for diagnostics.
        case invalid(String)

        /// Localization key for the import error.
        package var messageKey: String {
            switch self {
            case .notABackup: return "This file isn't a NotificationNanny backup."
            case .newerVersion: return "This backup was made by a newer version of NotificationNanny. Update NotificationNanny, then import it again."
            case .invalid: return "This backup has values NotificationNanny doesn't allow, so nothing was imported."
            }
        }
    }

    /// Validate the entire backup before applying any settings.
    func validatedBackup(_ data: Data) throws -> SettingsExport {
        let imported: SettingsExport
        do { imported = try JSONDecoder().decode(SettingsExport.self, from: data) } catch { throw BackupError.notABackup }
        let version = imported.schemaVersion ?? 1
        guard version <= Self.currentExportSchemaVersion else {
            NannyLogger.shared.log("Backup refused: schema v\(version), this version reads up to v\(Self.currentExportSchemaVersion)",
                                   level: .warn, tag: "Backup")
            throw BackupError.newerVersion
        }
        if let problem = Self.problem(in: imported) {
            NannyLogger.shared.log("Backup refused: \(problem)", level: .warn, tag: "Backup")
            throw BackupError.invalid(problem)
        }
        return imported
    }

    /// The first value outside what Settings lets you set, nil when there is none.
    static func problem(in b: SettingsExport) -> String? {
        func bad(_ v: Double, _ range: ClosedRange<Double>) -> Bool { !v.isFinite || !range.contains(v) }
        let offsets = -10_000.0...10_000.0
        func badPlacement(_ p: ScreenPlacement) -> Bool { bad(p.xOffset, offsets) || bad(p.yOffset, offsets) }
        func badTint(_ t: BannerTint?) -> Bool {
            t.map { [$0.r, $0.g, $0.b].contains { bad($0, BannerTint.componentRange) } || bad($0.strength, 0...1) } ?? false
        }
        func badGroups(_ groups: [AppGroup]) -> String? {
            for g in groups {
                if let s = g.bannerScale, bad(s, 0.5...2.5) { return "group banner size \(s)" }
                if badPlacement(g.placement) { return "group position offset" }
                if badTint(g.bannerTint) { return "group colour" }
            }
            return nil
        }
        if bad(b.bannerScale, 0.5...2.5) { return "banner size \(b.bannerScale)" }
        if bad(b.autoDismissSeconds, 0...300) { return "auto-dismiss \(b.autoDismissSeconds)" }
        if b.placements.values.contains(where: badPlacement) { return "position offset" }
        if badTint(b.bannerTint) || badTint(b.bannerTextTint) { return "banner colour" }
        if let s = b.customNotificationCenterScale, bad(s, 0.8...1.4) { return "Notification Center size \(s)" }
        if let o = b.customNotificationCenterTopOffset, bad(o, offsets) { return "Notification Center offset" }
        if let o = b.customNotificationCenterXOffset, bad(o, offsets) { return "Notification Center offset" }
        if badTint(b.customNotificationCenterTint) || badTint(b.customNotificationCenterTextTint) { return "Notification Center colour" }
        if let v = b.allAppsSoundVolume, bad(v, 0...1) { return "volume \(v)" }
        if (b.soundGroups ?? []).contains(where: { bad($0.volume, 0...1) }) { return "sound group volume" }
        if let p = badGroups(b.appGroups) { return p }
        for preset in b.presets {
            if bad(preset.bannerScale, 0.5...2.5) || bad(preset.autoDismissSeconds, 0...300)
                || preset.placements.values.contains(where: badPlacement) || badTint(preset.bannerTint) {
                return "preset \"\(preset.name)\""
            }
            if let p = badGroups(preset.appGroups) { return "preset \"\(preset.name)\": \(p)" }
        }
        return nil
    }

    func importData(_ data: Data) throws {
        let imported = try validatedBackup(data)
        placements          = imported.placements
        // Retain disconnected screens' stable keys so their placement resolves when they return.
        let screen = Self.resolveScreen(displayID: imported.targetDisplayID, stableKey: imported.targetDisplayUUID)
        targetDisplayID     = screen?.displayID ?? imported.targetDisplayID
        // Setting the ID stores the key of whichever display has it now; keep the backup's own.
        if let key = imported.targetDisplayUUID {
            defaults.set(key, forKey: Key.targetDisplayUUID)
        }
        autoDismissSeconds  = imported.autoDismissSeconds
        bannerScale         = imported.bannerScale
        bannerTint          = imported.bannerTint
        bannerTextTint      = imported.bannerTextTint
        bannerAnimation     = imported.bannerAnimation ?? .default
        holdWhileAsleep     = imported.holdWhileAsleep ?? false
        pauseWhileStreaming  = imported.pauseWhileStreaming
        avoidNCPanel        = imported.avoidNCPanel ?? true
        customNotificationCenter = imported.customNotificationCenter ?? false
        customNotificationCenterWidgets = imported.customNotificationCenterWidgets ?? false
        customNotificationCenterCover = imported.customNotificationCenterCover ?? false
        customNotificationCenterAppFilter = imported.customNotificationCenterAppFilter ?? false
        customNotificationCenterAnimation = imported.customNotificationCenterAnimation ?? .default
        customNotificationCenterScale = imported.customNotificationCenterScale ?? 1
        customNotificationCenterSide = imported.customNotificationCenterSide ?? .right
        customNotificationCenterDisplayID = imported.customNotificationCenterDisplayID ?? 0
        customNotificationCenterTopOffset = imported.customNotificationCenterTopOffset ?? 0
        customNotificationCenterXOffset = imported.customNotificationCenterXOffset ?? 0
        customNotificationCenterOwnBackground = imported.customNotificationCenterOwnBackground ?? false
        customNotificationCenterTint = imported.customNotificationCenterTint
        customNotificationCenterOwnText = imported.customNotificationCenterOwnText ?? false
        customNotificationCenterTextTint = imported.customNotificationCenterTextTint
        protectDesktopWidgets = imported.protectDesktopWidgets ?? true
        followActiveScreen  = imported.followActiveScreen ?? false
        redactBannerContent = imported.redactBannerContent ?? false
        newestBannerAtBottom = imported.newestBannerAtBottom ?? false
        pruneOldNotifications = imported.pruneOldNotifications ?? false
        selfCheckAfterUpdates = imported.selfCheckAfterUpdates ?? false
        appGroups           = imported.appGroups
        soundGroups         = imported.soundGroups ?? []
        allAppsSound        = imported.allAppsSound
        allAppsSoundVolume  = imported.allAppsSoundVolume ?? 1
        presets             = imported.presets
        if let on = imported.isEnabled { isEnabled = on }
        if let hide = imported.hideMenuBarIcon { hideMenuBarIcon = hide }
        if let look = imported.settingsAppearance { settingsAppearance = look }
        if let apps = imported.knownAppNames {
            knownAppNames = Array(Set(knownAppNames).union(apps.filter { !$0.isEmpty })).sorted()
        }
        flushPendingSaves()
    }

    func saveCurrentAsPreset(name: String) {
        let preset = Preset(
            name: name,
            placements: placements,
            targetDisplayID: targetDisplayID,
            targetDisplayUUID: defaults.string(forKey: Key.targetDisplayUUID),
            autoDismissSeconds: autoDismissSeconds,
            bannerScale: bannerScale,
            bannerTint: bannerTint,
            holdWhileAsleep: holdWhileAsleep,
            pauseWhileStreaming: pauseWhileStreaming,
            appGroups: appGroups,
            bannerAnimation: bannerAnimation
        )
        presets.append(preset)
    }

    func applyPreset(_ preset: Preset) {
        placements         = preset.placements
        let screen = Self.resolveScreen(displayID: preset.targetDisplayID, stableKey: preset.targetDisplayUUID)
        targetDisplayID    = screen?.displayID ?? preset.targetDisplayID
        if let key = preset.targetDisplayUUID { defaults.set(key, forKey: Key.targetDisplayUUID) }
        autoDismissSeconds = preset.autoDismissSeconds
        bannerScale        = preset.bannerScale
        bannerTint         = preset.bannerTint
        holdWhileAsleep    = preset.holdWhileAsleep
        pauseWhileStreaming = preset.pauseWhileStreaming
        appGroups          = preset.appGroups
        bannerAnimation    = preset.bannerAnimation
        flushPendingSaves()
    }

    func deletePreset(_ preset: Preset) {
        presets.removeAll { $0.id == preset.id }
    }

    /// Restore defaults through the complete backup schema and end any snooze.
    /// Keep learned app names, which are not user settings.
    package func resetAllSettings() {
        let name = "NotificationNanny-reset-\(UUID().uuidString)"
        guard let freshDefaults = UserDefaults(suiteName: name) else { return }
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        let fresh = AppSettings(defaults: freshDefaults,
                                knownAppsFileURL: FileManager.default.temporaryDirectory.appendingPathComponent("\(name).json"))
        endSnooze()
        if let data = try? fresh.exportData() { try? importData(data) }
        flushPendingSaves()
    }

    private func savePlacements() {
        if let data = try? JSONEncoder().encode(placements) { defaults.set(data, forKey: Key.placements) }
    }

    private func savePresets() {
        if let data = try? JSONEncoder().encode(presets) { defaults.set(data, forKey: Key.presets) }
    }

    private func saveAppGroups() {
        if let data = try? JSONEncoder().encode(appGroups) { defaults.set(data, forKey: Key.appGroups) }
    }

    private func saveSoundGroups() {
        if let data = try? JSONEncoder().encode(soundGroups) { defaults.set(data, forKey: Key.soundGroups) }
    }

    private func saveKnownApps() {
        defaults.set(knownAppNames, forKey: Key.knownApps)
        if let data = try? JSONEncoder().encode(knownAppNames) {
            try? data.write(to: self.knownAppsFileURL, options: .atomic)
        }
    }

    private func migrateLegacyPlacementKeys() {
        var updated = placements
        var migrated = 0
        for screen in NSScreen.screens {
            let legacyKey = String(screen.displayID)
            guard let legacy = updated[legacyKey] else { continue }
            let stableKey = screen.stableDisplayKey
            if updated[stableKey] == nil { updated[stableKey] = legacy }
            updated.removeValue(forKey: legacyKey)
            migrated += 1
        }
        guard migrated > 0 else { return }
        placements = updated
        savePlacements()
        NannyLogger.shared.log("Migrated \(migrated) placement(s) to stable per-display keys", tag: "Display")
    }

    private func backfillTargetDisplayUUID() {
        guard defaults.string(forKey: Key.targetDisplayUUID) == nil,
              let key = Self.stableKey(forDisplayID: targetDisplayID) else { return }
        defaults.set(key, forKey: Key.targetDisplayUUID)
        NannyLogger.shared.log("Backfilled stable key for forced display id=\(targetDisplayID)", tag: "Display")
    }

    private func backfillGroupTargetDisplayUUIDs() {
        var updated = appGroups
        var changed = false
        for i in updated.indices {
            guard updated[i].targetDisplayID != 0, updated[i].targetDisplayUUID == nil,
                  let key = Self.stableKey(forDisplayID: updated[i].targetDisplayID) else { continue }
            updated[i].targetDisplayUUID = key
            changed = true
        }
        guard changed else { return }
        appGroups = updated
        saveAppGroups()
        NannyLogger.shared.log("Backfilled stable key(s) for exception-group forced displays", tag: "Display")
    }
}

extension AppSettings: NotificationSettingsProviding {
    package var settingsDidChange: AnyPublisher<Void, Never> {
        objectWillChange.map { _ in () }.eraseToAnyPublisher()
    }
}
