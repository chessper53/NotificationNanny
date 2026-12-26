import AppKit

/// The permission that lets NotificationNanny read and move Notification Center's banners.
/// Apple has moved it twice: Accessibility up to macOS 26, Device Control and Data Access in
/// 27.0 to 27.2, and System & App Protection Override from 27.3, which also stopped apps from
/// adding themselves and broke the old link to the pane.
enum ControlPermission {
    enum Pane: Equatable {
        case accessibility
        case deviceControl
        case protectionOverride
    }

    static func pane(for version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Pane {
        if version.majorVersion < 27 { return .accessibility }
        if version.majorVersion == 27, version.minorVersion < 3 { return .deviceControl }
        return .protectionOverride
    }

    /// Up to 27.2 the old link opens the pane itself. From 27.3 it lands nowhere, so open
    /// Privacy & Security, where the new pane is listed, and let the steps say the rest.
    static func settingsURL(for pane: Pane) -> URL {
        switch pane {
        case .accessibility, .deviceControl:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .protectionOverride:
            URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!
        }
    }

    /// Where to find the switch, in this Mac's words; nil while the system prompt covers it.
    @MainActor static func steps(for pane: Pane) -> String? {
        let loc = LocalizationManager.shared
        switch pane {
        case .accessibility:
            return nil
        case .deviceControl:
            return loc.string("In System Settings, open Privacy & Security, then Device Control and Data Access, and turn on NotificationNanny.")
        case .protectionOverride:
            return loc.string("In System Settings, open Privacy & Security, then \"System & App Protection Override\". Click +, choose NotificationNanny and allow it.")
        }
    }

    /// Ask macOS, which lists the app as requesting access. Up to 27.2 the system's prompt
    /// then opens the pane; from 27.3 its link doesn't, so open Privacy & Security ourselves.
    @MainActor static func request(pane: Pane = pane()) {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        guard pane == .protectionOverride else { return }
        NSWorkspace.shared.open(settingsURL(for: pane))
    }
}
