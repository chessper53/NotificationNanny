import SwiftUI
import AppKit
import UserNotifications

package struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var repositioner: NotificationRepositioner
    @EnvironmentObject var launchAtLogin: LaunchAtLogin
    @ObservedObject private var loc = LocalizationManager.shared
    @ObservedObject private var updates = UpdateAvailability.shared
    @ObservedObject private var whatsNew = WhatsNewModel.shared

    enum NavTab: Hashable { case position, presets, general, permissions, banner, notificationCenter, sounds, help, debug }

    @State private var activeTab: NavTab = .position
    /// The exception group open in Position and Banner, nil for All apps; shared so switching
    /// between the two keeps it.
    @State private var groupScope: UUID?
    @State private var isBannerDismissed = false
    @State private var permissionJustGranted = false
    @StateObject private var brewUpdater = HomebrewUpdater()

    package init() {}

    /// Minimum content size that keeps the sidebar and scrolling tabs usable. The width fits the
    /// widest fixed preview, the Notification Center tab's 438 points, in its card beside the
    /// sidebar.
    package static let minimumContentSize = CGSize(width: 660, height: 412)
    /// The widest a tab's content gets, padding included.
    static let contentMaxWidth: CGFloat = 600

    package var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if !repositioner.hasAccessibilityPermission || permissionJustGranted {
                    accessibilityBanner(granted: permissionJustGranted)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let newer = updates.newerVersion, !isBannerDismissed {
                    updateBanner(version: newer)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.35), value: repositioner.hasAccessibilityPermission)
            .animation(.easeInOut(duration: 0.35), value: updates.newerVersion)
            .animation(.easeInOut(duration: 0.35), value: isBannerDismissed)
            // The colour panel belongs to a well on the tab being left.
            .onChange(of: activeTab) { ColorPanelPresenter.shared.close() }
            .onChange(of: settings.appGroups) { _, groups in
                if let id = groupScope, !groups.contains(where: { $0.id == id }) { groupScope = nil }
            }
            .onDisappear { ColorPanelPresenter.shared.close() }
            .onChange(of: repositioner.hasAccessibilityPermission) { _, granted in
                guard granted else { return }
                permissionJustGranted = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    withAnimation(.easeInOut(duration: 0.35)) { permissionJustGranted = false }
                }
            }

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    // Use symbols available on macOS 14; order placement, appearance, saved setups,
                    // then app preferences.
                    sidebarItem("Position",   systemImage: "rectangle.inset.topright.filled", tab: .position)
                    sidebarItem("Banner",     systemImage: "paintpalette",            tab: .banner)
                    sidebarItem("Notification Center", systemImage: "rectangle.rightthird.inset.filled", tab: .notificationCenter)
                    // Hidden for now: Sounds needs further testing before release.
                    // sidebarItem("Sounds",     systemImage: "speaker.wave.2",          tab: .sounds)
                    sidebarItem("Presets",    systemImage: "rectangle.stack",         tab: .presets)
                    sidebarItem("General",    systemImage: "gearshape",               tab: .general)
                    sidebarItem("Permissions", systemImage: "lock.shield",            tab: .permissions)
                    Spacer()
                    sidebarItem("Diagnostics", systemImage: "stethoscope",            tab: .debug)
                    sidebarItem("Help",       systemImage: "questionmark.circle",     tab: .help)
                    Divider().padding(.horizontal, 8).padding(.vertical, 4)
                    Button {
                        settings.isEnabled.toggle()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: settings.isEnabled ? "pause.circle" : "play.circle")
                                .frame(width: 16, alignment: .center)
                            LocalizedText(settings.isEnabled ? "Disable" : "Enable")
                            Spacer()
                        }
                        .font(.callout)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                        .foregroundStyle(settings.isEnabled ? Color.orange.opacity(0.8) : Color.green.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    Button {
                        NSApplication.shared.terminate(nil)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "power").frame(width: 16, alignment: .center)
                            LocalizedText("Quit")
                            Spacer()
                        }
                        .font(.callout)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                        .foregroundStyle(Color.nannyMuted(0.45))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("q")
                    Group {
                        if let newer = updates.newerVersion, isBannerDismissed {
                            Button {
                                withAnimation(.easeInOut(duration: 0.35)) { isBannerDismissed = false }
                            } label: {
                                HStack(spacing: 4) {
                                    Text("v\(appVersion)")
                                    Image(systemName: "arrow.up.circle.fill")
                                        .font(.system(size: 8))
                                        .foregroundStyle(Color.nannyAccent)
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(String(format: loc.string("v%@ available. Click to update."), newer))
                        } else {
                            Text("v\(appVersion)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                }
                .padding(8)
                .frame(width: 150)
                .frame(maxHeight: .infinity)
                .background(Color.nannySidebar)

                Divider()

                ScrollView {
                    VStack(spacing: 14) {
                        switch activeTab {
                        case .position:   PositionTabView(scope: $groupScope)
                        case .banner:     BannerTabView(scope: $groupScope)
                        case .notificationCenter: NotificationCenterTabView()
                        case .sounds:     SoundsTabView()
                        case .presets:    PresetsTabView()
                        case .general:    GeneralTabView()
                        case .permissions: PermissionsTabView()
                        case .help:       HelpTabView()
                        case .debug:      DebugTabView()
                        }
                    }
                    .padding(16)
                    // Limit stretching on wide windows.
                    .frame(maxWidth: Self.contentMaxWidth)
                    .frame(maxWidth: .infinity)
                }
                // Take only the room beside the sidebar: content wider than that pushed the whole
                // window's content sideways, cutting the sidebar off.
                .frame(minWidth: 0, maxWidth: .infinity)
                .clipped()
                .id(activeTab)
            }
        }
        .frame(minWidth: Self.minimumContentSize.width, maxWidth: .infinity,
               minHeight: Self.minimumContentSize.height, maxHeight: .infinity)
        .background(Color.nannyWindow)
        .background(WindowAppearance(appearance: settings.settingsAppearance.nsAppearance))
        .tint(Color.nannyProminent)
        // Drawn inside the window rather than as a real sheet: a sheet disables the window's
        // traffic lights, which then look washed out over the dark title bar.
        .overlay {
            if let version = whatsNew.version {
                ZStack {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {}
                    WhatsNewSheet(version: version, lines: whatsNew.lines) { whatsNew.close() }
                        .tint(Color.nannyProminent)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: whatsNew.version)
        .onAppear {
            repositioner.refreshAccessibilityStatus()
            if repositioner.hasAccessibilityPermission, !repositioner.isObserving {
                repositioner.startObserving()
            }
            Task { await updates.checkNow() }
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private func sidebarItem(_ labelKey: String, systemImage: String, tab: NavTab) -> some View {
        Button { activeTab = tab } label: {
            HStack(spacing: 8) {
                Image(systemName: systemImage).frame(width: 16, alignment: .center)
                    .foregroundStyle(activeTab == tab ? Color.nannySelectedIcon : Color.nannyMuted(0.55))
                LocalizedText(labelKey)
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .background(
                activeTab == tab ? Color.nannyWash(0.25) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8)
            )
            .foregroundStyle(activeTab == tab ? Color.nannyStrong : Color.nannyMuted(0.55))
        }
        .buttonStyle(.plain)
    }

    private func accessibilityBanner(granted: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: granted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .font(.callout)
                .foregroundStyle(granted ? .green : .orange)
                .animation(.easeInOut(duration: 0.2), value: granted)
            VStack(alignment: .leading, spacing: 1) {
                LocalizedText(granted ? "Accessibility access granted" : "Accessibility access required")
                    .font(.callout.weight(.semibold))
                    .animation(.easeInOut(duration: 0.2), value: granted)
                if !granted {
                    LocalizedText("NotificationNanny needs this to reposition and intercept notification banners.")
                        .font(.caption2)
                        .foregroundStyle(Color.nannyMuted(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                    // The pane has moved across macOS versions; say where it is on this one.
                    if let steps = ControlPermission.steps(for: ControlPermission.pane()) {
                        Text(steps)
                            .font(.caption2)
                            .foregroundStyle(Color.nannyMuted(0.65))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if activeTab != .permissions {
                        Button(loc.string("See all permissions")) { activeTab = .permissions }
                            .buttonStyle(.plain)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color.nannyAccent)
                            .padding(.top, 2)
                    }
                }
            }
            Spacer()
            if !granted {
                Button(loc.string("Grant Access")) { repositioner.requestAccessibilityPermission() }
                    .buttonStyle(.nannyProminent)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background((granted ? Color.green : Color.orange).opacity(0.18))
        .animation(.easeInOut(duration: 0.3), value: granted)
    }

    private func updateBanner(version: String) -> some View {
        HStack(spacing: 10) {
            Group {
                switch brewUpdater.state {
                case .idle:
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.green).font(.callout)
                case .running:
                    ProgressView().controlSize(.small)
                case .succeeded:
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green).font(.callout)
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.callout)
                }
            }
            .frame(width: 18, alignment: .center)

            VStack(alignment: .leading, spacing: 1) {
                switch brewUpdater.state {
                case .idle:
                    Text(String(format: loc.string("v%@ is available"), version))
                        .font(.callout.weight(.semibold))
                case .running:
                    LocalizedText("Updating via Homebrew…")
                        .font(.callout.weight(.semibold))
                    if let last = brewUpdater.outputLines.last {
                        Text(last)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Color.nannyMuted(0.5))
                            .lineLimit(1)
                    }
                case .succeeded:
                    Text(String(format: loc.string("Updated to v%@"), version))
                        .font(.callout.weight(.semibold))
                    LocalizedText("Relaunch to apply changes")
                        .font(.caption2).foregroundStyle(.secondary)
                case .failed(let msg):
                    LocalizedText("Update failed")
                        .font(.callout.weight(.semibold))
                    Text(msg)
                        .font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            switch brewUpdater.state {
            case .idle:
                if InstallSource.current == .homebrew {
                    Button(loc.string("Update Now")) { brewUpdater.start() }
                        .buttonStyle(.nannyProminent).controlSize(.small)
                } else {
                    Button(loc.string("View Release")) {
                        NSWorkspace.shared.open(URL(string: "https://github.com/chessper53/NotificationNanny/releases/latest")!)
                    }
                    .buttonStyle(.nannyProminent).controlSize(.small)
                }
            case .running:
                EmptyView()
            case .succeeded:
                Button(loc.string("Relaunch")) { brewUpdater.relaunch() }
                    .buttonStyle(.nannyProminent).controlSize(.small)
            case .failed:
                Button(loc.string("View Release")) {
                    NSWorkspace.shared.open(URL(string: "https://github.com/chessper53/NotificationNanny/releases/latest")!)
                }
                .buttonStyle(.nannyProminent).controlSize(.small)
            }

            if brewUpdater.state != .running {
                Button {
                    withAnimation(.easeInOut(duration: 0.35)) { isBannerDismissed = true }
                } label: {
                    Image(systemName: "xmark").font(.caption2.weight(.bold))
                }
                .buttonStyle(.plain).foregroundStyle(Color.nannyMuted(0.5))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(updateBannerAccent.opacity(0.12))
    }

    private var updateBannerAccent: Color {
        if case .failed = brewUpdater.state { return .orange }
        return .green
    }
}

/// Set appearance on NSWindow to update AppKit chrome and reliably restore system appearance.
private struct WindowAppearance: NSViewRepresentable {
    let appearance: NSAppearance?

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.target = appearance
        probe.window?.appearance = appearance
    }

    final class Probe: NSView {
        var target: NSAppearance?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.appearance = target
        }
    }
}

