import SwiftUI
import AppKit
import UserNotifications

/// Every permission NotificationNanny uses, what it's for, and whether it's on, in one place.
struct PermissionsTabView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var repositioner: NotificationRepositioner
    @EnvironmentObject var launchAtLogin: LaunchAtLogin
    @ObservedObject private var loc = LocalizationManager.shared
    @ObservedObject private var screenRecording = ScreenRecordingPermission.shared
    @State private var notifications: UNAuthorizationStatus?
    /// The permission waiting for confirmation before it's taken back.
    @State private var removing: PermissionReset.Service?
    @State private var removeFailed: PermissionReset.Service?

    /// Grants made in System Settings don't announce themselves; look again while the tab is open.
    private let recheck = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private enum Grant { case on, off, notNeeded }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LocalizedText("What NotificationNanny may use on this Mac, and what for. It asks only when a feature you turn on needs it.")
                .font(.callout)
                .foregroundStyle(Color.nannyMuted(0.55))
                .fixedSize(horizontal: false, vertical: true)

            section("Basic functionality", noteKey: "Without this, NotificationNanny can't read, move or restyle any banner.") {
                row(title: Text(controlTitle), state: repositioner.hasAccessibilityPermission ? .on : .off,
                    statusKey: repositioner.hasAccessibilityPermission ? "Allowed" : "Not allowed",
                    noteKey: "Reads the banners Notification Center shows and moves them. Without it, NotificationNanny can't do anything.",
                    failed: removeFailed == .accessibility) {
                    if repositioner.hasAccessibilityPermission {
                        Button(loc.string("Remove Access")) { removing = .accessibility }.buttonStyle(.nannyDestructive)
                    } else {
                        Button(loc.string("Grant Access")) { repositioner.requestAccessibilityPermission() }
                            .buttonStyle(.nannyProminent)
                    }
                }
            }

            section("Only for certain features", noteKey: "macOS asks only when you turn on the feature that uses it. Everything else works without them.") {
                row(title: LocalizedText("Screen Recording"), state: screenRecordingState,
                    forKeys: ["Show widgets", "Hide the native panel completely"],
                    statusKey: screenRecording.isGranted ? "Allowed"
                        : screenRecordingNeeded ? "Not allowed" : "Not needed with your settings",
                    noteKey: "Only for NotificationNanny's Notification Center: to show widgets, and to cover the native panel while it opens. The pictures stay in memory and are never saved.",
                    failed: removeFailed == .screenRecording) {
                    if screenRecording.isGranted {
                        Button(loc.string("Remove Access")) { removing = .screenRecording }.buttonStyle(.nannyDestructive)
                    } else {
                        // macOS prompts only the first time; after that, the pane is the way.
                        let allow = Button(loc.string("Allow Screen Recording")) {
                            screenRecording.request()
                            screenRecording.openSystemSettings()
                        }
                        // Amber only when a setting that's on is waiting for it.
                        if screenRecordingNeeded { allow.buttonStyle(.nannyProminent) } else { allow.buttonStyle(.nannySecondary) }
                    }
                }
                Divider().padding(.leading, 14)
                row(title: LocalizedText("Notifications"), state: notificationsState,
                    forKeys: ["Send Test Notification"],
                    statusKey: notificationsStatusKey,
                    noteKey: "Only for Send Test Notification. Without it, test notifications come from Script Editor. macOS lets only System Settings turn them off.") {
                    if notifications == .notDetermined {
                        Button(loc.string("Ask Now")) { askForNotifications() }.buttonStyle(.nannySecondary)
                    } else if notifications != nil {
                        Button(loc.string("Open System Settings")) { Self.openNotificationSettings() }
                            .buttonStyle(.nannySecondary)
                    }
                }
                Divider().padding(.leading, 14)
                row(title: LocalizedText("Login item"), state: launchAtLogin.isEnabled ? .on : .notNeeded,
                    forKeys: ["Launch at login"],
                    statusKey: launchAtLogin.isEnabled ? "On" : "Off",
                    noteKey: "Opens NotificationNanny when you log in. macOS lists it under Login Items.") {
                    Toggle("", isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.setEnabled($0) }))
                        .labelsHidden().toggleStyle(.nannySwitch)
                }
            }

            SettingsNote("Never asked for: Full Disk Access, Photos, Contacts, Calendars, Camera, Microphone or Location.")
                .padding(.leading, 4)
        }
        .onAppear(perform: refresh)
        .onReceive(recheck) { _ in refresh() }
        .confirmationDialog(loc.string("Remove this permission?"),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { service in
            Button(loc.string("Remove Access"), role: .destructive) { remove(service) }
            Button(loc.string("Cancel"), role: .cancel) {}
        } message: { service in
            Text(removalMessage(service))
        }
    }

    private func removalMessage(_ service: PermissionReset.Service) -> String {
        switch service {
        case .accessibility:
            // Granting again from 27.3 means adding the app with + in System Settings.
            let again = ControlPermission.pane() == .protectionOverride
                ? " " + loc.string("Allowing it again takes a few steps in System Settings.") : ""
            return loc.string("NotificationNanny stops moving and restyling banners until you allow it again.") + again
        case .screenRecording:
            return loc.string("Widgets and the cover over the native panel stop working. macOS may apply it only after NotificationNanny restarts.")
        }
    }

    private func remove(_ service: PermissionReset.Service) {
        removeFailed = nil
        Task {
            let ok = await PermissionReset.reset(service)
            if !ok { removeFailed = service }
            refresh()
        }
    }

    private func askForNotifications() {
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            refresh()
        }
    }

    // MARK: State

    /// The name macOS gives the main permission on this version; see ControlPermission.
    private var controlTitle: String {
        switch ControlPermission.pane() {
        case .accessibility: loc.string("Accessibility")
        case .deviceControl: loc.string("Device Control and Data Access")
        case .protectionOverride: "System & App Protection Override"
        }
    }

    private var screenRecordingNeeded: Bool {
        settings.customNotificationCenter && (settings.customNotificationCenterWidgets || settings.customNotificationCenterCover)
    }

    private var screenRecordingState: Grant {
        screenRecording.isGranted ? .on : screenRecordingNeeded ? .off : .notNeeded
    }

    private var notificationsState: Grant {
        switch notifications {
        case .authorized, .provisional, .ephemeral: .on
        case .denied: .off
        default: .notNeeded
        }
    }

    private var notificationsStatusKey: String {
        switch notifications {
        case .authorized, .provisional, .ephemeral: "Allowed"
        case .denied: "Not allowed"
        default: "Not asked yet"
        }
    }

    private func refresh() {
        repositioner.refreshAccessibilityStatus()
        screenRecording.refresh()
        launchAtLogin.refresh()
        // Notification settings need a bundle; the snapshot tests render this without one.
        guard Bundle.main.bundleIdentifier != nil else { return }
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            if status != notifications { notifications = status }
        }
    }

    private static func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Layout

    @ViewBuilder
    private func section<Content: View>(_ titleKey: String, noteKey: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                LocalizedText(titleKey)
                    .textCase(.uppercase)
                    .font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).kerning(0.5)
                SettingsNote(noteKey)
            }
            .padding(.leading, 4)
            VStack(spacing: 0) { content() }
                .settingsCardBackground()
        }
    }

    /// `forKeys` names the settings that use the permission, as Settings labels them.
    private func row<Title: View, Action: View>(title: Title, state: Grant, forKeys: [String] = [],
                                                statusKey: String, noteKey: String, failed: Bool = false,
                                                @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .top, spacing: 10) {
            icon(state).frame(width: 16).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title.font(.callout)
                    LocalizedText(statusKey).font(.caption2)
                        .foregroundStyle(state == .on ? Color.nannyAccent : Color.nannyMuted(0.5))
                }
                if !forKeys.isEmpty {
                    Text(loc.string("For:") + " " + forKeys.map(loc.string).joined(separator: ", "))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.nannyMuted(0.6))
                }
                SettingsNote(noteKey)
                if failed {
                    LocalizedText("Couldn't remove it. Turn it off in System Settings instead.")
                        .font(.caption2).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            action().controlSize(.small)
        }
        .settingsListRow()
    }

    @ViewBuilder
    private func icon(_ state: Grant) -> some View {
        switch state {
        case .on: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.nannyAccent)
        case .off: Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
        case .notNeeded: Image(systemName: "minus.circle").foregroundStyle(Color.nannyMuted(0.4))
        }
    }
}
