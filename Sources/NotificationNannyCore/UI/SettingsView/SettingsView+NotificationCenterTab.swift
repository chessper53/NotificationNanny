import AppKit
import SwiftUI

/// Native defaults with banner color inheritance; additional features start disabled.
struct NotificationCenterTabView: View {
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var permission = ScreenRecordingPermission.shared
    @ObservedObject private var loc = LocalizationManager.shared

    @State private var previewReplay = 0

    private var screens: [NSScreen] { NSScreen.screens }

    /// Preview the selected display, or the Settings window's display when following the clicked
    /// clock.
    private var previewScreen: NSScreen {
        screens.first { $0.displayID == settings.customNotificationCenterDisplayID } ?? NSScreen.main ?? screens[0]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            mainCard
            if settings.customNotificationCenter {
                positionCard
                sizeCard
                backgroundCard
                textCard
                animationCard
                extrasCard

                Button { NCPanelTakeover.pressMenuBarClock() } label: {
                    Label {
                        LocalizedText("Open Notification Center")
                    } icon: {
                        Image(systemName: "rectangle.rightthird.inset.filled")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.nannyProminent).controlSize(.regular)
            }
        }
        .onAppear { permission.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permission.refresh()
        }
    }

    // MARK: Enable panel and widgets

    private var mainCard: some View {
        SettingsCard {
            SettingsToggleRow("Use NotificationNanny's Notification Center",
                              isOn: $settings.customNotificationCenter)
            SettingsToggleRow("Automatically remove notifications older than the 25 newest",
                              isOn: $settings.pruneOldNotifications)
            SettingsNote("NotificationNanny can show its own list when you click the clock, in place of the Notification Center panel. Your notifications stay in Notification Center: this is another view of them, and everything you do in it goes back there.")

            if settings.customNotificationCenter {
                Divider()
                SettingsToggleRow("Hide the native panel completely", isOn: Binding(
                    get: { settings.customNotificationCenterCover },
                    set: { on in
                        settings.customNotificationCenterCover = on
                        if on, !permission.isGranted { permission.request() }
                    }
                ))
                .padding(.leading, 12)
                SettingsNote("Turn this on if the native Notification Center briefly flashes before yours appears. NotificationNanny then covers that spot with a picture of your screen while it opens, which needs Screen Recording.")
                    .padding(.leading, 12)
                Divider()
                SettingsToggleRow("Show widgets", isOn: Binding(
                    get: { settings.customNotificationCenterWidgets },
                    set: { on in
                        settings.customNotificationCenterWidgets = on
                        if on, !permission.isGranted { permission.request() }
                    }
                ))
                .padding(.leading, 12)
                SettingsNote("Widgets are drawn by their own apps, so NotificationNanny can only show them as live pictures of the real ones. That needs Screen Recording. Leave this off and widgets are simply left out.")
                    .padding(.leading, 12)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    LocalizedText("Widgets are in beta and can make Notification Center slower to open for now.")
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.orange)
                .padding(.leading, 12)
                if settings.customNotificationCenterCover || settings.customNotificationCenterWidgets {
                    Divider()
                    permissionRow
                }
            }
        }
    }

    private var permissionRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: permission.isGranted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(permission.isGranted ? Color.nannyAccent : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                LocalizedText(permission.isGranted ? "Screen Recording is allowed" : "Screen Recording isn't allowed yet")
                    .font(.callout)
                if !permission.isGranted {
                    SettingsNote("Allow NotificationNanny in System Settings. If you just did, quit and reopen NotificationNanny: macOS only applies it after a restart.")
                }
            }
            Spacer()
            if !permission.isGranted {
                VStack(alignment: .trailing, spacing: 6) {
                    Button(loc.string("Allow Screen Recording")) { permission.request() }
                        .buttonStyle(.nannyProminent)
                    Button(loc.string("Open System Settings")) { permission.openSystemSettings() }
                        .buttonStyle(.nannySecondary)
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: Position

    private var isDefaultPlace: Bool {
        settings.customNotificationCenterSide == .right && settings.customNotificationCenterTopOffset == 0
            && settings.customNotificationCenterXOffset == 0
    }

    private var positionCard: some View {
        SettingsCard {
            SettingsCardHeader(titleKey: "Position") {
                DisplayPicker(selection: $settings.customNotificationCenterDisplayID,
                              resolved: screens.first { $0.displayID == settings.customNotificationCenterDisplayID },
                              zeroLabelKey: "Where you click the clock")
                    .controlSize(.small).fixedSize()
            }
            NCPanelPositionTile(screen: previewScreen,
                                side: $settings.customNotificationCenterSide,
                                topOffset: $settings.customNotificationCenterTopOffset,
                                xOffset: $settings.customNotificationCenterXOffset)
                .frame(maxWidth: .infinity)
            HStack(spacing: 6) {
                LocalizedText(settings.customNotificationCenterSide.labelKey)
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                if !isDefaultPlace, let offsets = offsetSummary {
                    Text(offsets).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                }
                Spacer()
                SettingsTextButton(titleKey: "Reset", disabled: isDefaultPlace) {
                    settings.customNotificationCenterSide = .right
                    settings.customNotificationCenterTopOffset = 0
                    settings.customNotificationCenterXOffset = 0
                }
            }
            SettingsNote(isDefaultPlace && settings.customNotificationCenterDisplayID == 0
                         ? "As macOS. Drag it anywhere on the preview."
                         : "Drag it anywhere on the preview.")
        }
    }

    private var offsetSummary: String? {
        let x = Int(settings.customNotificationCenterXOffset.rounded())
        let y = Int(settings.customNotificationCenterTopOffset.rounded())
        guard x != 0 || y != 0 else { return nil }
        return "\(x >= 0 ? "+" : "")\(x), +\(y) px"
    }

    // MARK: Size

    private var sizeCard: some View {
        SettingsCard {
            SettingsCardHeader(titleKey: "Size") {
                SettingsTextButton(titleKey: "Reset", disabled: abs(settings.customNotificationCenterScale - 1) < 0.01) {
                    settings.customNotificationCenterScale = 1
                }
            }
            SettingsScaleSlider(value: $settings.customNotificationCenterScale, range: 0.8...1.4)
        }
    }

    // MARK: Colors

    private var backgroundCard: some View {
        let own = settings.customNotificationCenterOwnBackground
        let tint = settings.customNotificationCenterTint
        return SettingsCard {
            SettingsCardHeader("Background Color")
            ColorSwatchRow(isDefault: own && tint == nil,
                           current: own ? tint?.color : nil,
                           defaultHelpKey: "No tint: the system's look.",
                           onDefault: {
                               settings.customNotificationCenterOwnBackground = true
                               settings.customNotificationCenterTint = nil
                           },
                           onPick: {
                               settings.customNotificationCenterOwnBackground = true
                               settings.customNotificationCenterTint = SettingsColors.tint(
                                   of: $0, strength: settings.customNotificationCenterTint?.strength ?? 1)
                           }) {
                FollowChip(titleKey: "Same as banners", selected: !own) {
                    settings.customNotificationCenterOwnBackground = false
                }
            }
            if own, let tint {
                TintStrengthSlider(value: Binding(
                    get: { settings.customNotificationCenterTint?.strength ?? tint.strength },
                    set: { settings.customNotificationCenterTint?.strength = $0 }
                ))
            }
            SettingsNote(!own ? "Same as your banners, and per app where your exception groups set one."
                         : tint == nil ? "No tint: the system's look." : "One tint for every row.")
        }
    }

    private var textCard: some View {
        let own = settings.customNotificationCenterOwnText
        let tint = settings.customNotificationCenterTextTint
        return SettingsCard {
            SettingsCardHeader("Text Color")
            ColorSwatchRow(isDefault: own && tint == nil,
                           current: own ? tint?.color : nil,
                           presets: SettingsColors.textPresets,
                           onDefault: {
                               settings.customNotificationCenterOwnText = true
                               settings.customNotificationCenterTextTint = nil
                           },
                           onPick: {
                               settings.customNotificationCenterOwnText = true
                               settings.customNotificationCenterTextTint = SettingsColors.tint(of: $0)
                           }) {
                FollowChip(titleKey: "Same as banners", selected: !own) {
                    settings.customNotificationCenterOwnText = false
                }
            }
            SettingsNote(!own ? "Same as your banners."
                         : tint == nil ? "Default. Follows system appearance" : "Custom text color active.")
        }
    }

    // MARK: Animation

    private var animationCard: some View {
        SettingsCard {
            SettingsCardHeader(titleKey: "Animation") {
                CardActionButton.replay { previewReplay &+= 1 }
            }
            AnimationPreviewPane(animation: settings.customNotificationCenterAnimation, replay: previewReplay,
                                 tint: previewTint, textColor: previewTextColor)
                .animationPreviewWell { previewReplay &+= 1 }
            AnimationChipGrid(selected: settings.customNotificationCenterAnimation) {
                settings.customNotificationCenterAnimation = $0
                previewReplay &+= 1
            }
            SettingsNote(settings.customNotificationCenterAnimation == .default
                         ? "As macOS: in from the edge of the screen."
                         : "How it comes in when you click the clock, and goes when it closes.")
        }
    }

    private var previewTint: Color {
        settings.customNotificationCenterOwnBackground
            ? settings.customNotificationCenterTint?.background ?? .clear
            : settings.bannerTint?.background ?? .clear
    }

    private var previewTextColor: Color? {
        settings.customNotificationCenterOwnText ? settings.customNotificationCenterTextTint?.color
            : settings.effectiveBannerTextColor
    }

    // MARK: Extras

    private var extrasCard: some View {
        SettingsCard {
            SettingsCardHeader("Extras")
            SettingsToggleRow("App filter above your notifications", isOn: $settings.customNotificationCenterAppFilter)
            SettingsNote("Adds a row of app buttons above your notifications, to show one app at a time. macOS's Notification Center doesn't have this, so it starts off.")
        }
    }
}

/// Drag the panel preview at native scale; its center's screen third selects the anchor side.
private struct NCPanelPositionTile: View {
    let screen: NSScreen
    @Binding var side: NCPanelSide
    @Binding var topOffset: Double
    @Binding var xOffset: Double
    var maxWidth: CGFloat = 438
    var maxHeight: CGFloat = 260

    /// Retain the pointer's grab offset to avoid jumping at drag start.
    @State private var grab: CGSize?

    private static let rowSize = CGSize(width: 344, height: 58)
    private static let rowGap: CGFloat = 6
    private static let rows = 3
    private static var columnHeight: CGFloat { rowSize.height * CGFloat(rows) + rowGap * CGFloat(rows - 1) }
    /// Snap within this distance of the side anchor or native top offset.
    private static let magnet: CGFloat = 8

    /// Unshifted column origin for each horizontal anchor.
    private static func base(_ side: NCPanelSide, width: CGFloat) -> CGFloat {
        switch side {
        case .right: return width - CustomNCPanelController.rightInset - rowSize.width
        case .center: return (width - rowSize.width) / 2
        case .left: return CustomNCPanelController.rightInset
        }
    }

    var body: some View {
        let frame = screen.frame
        let menuBar = max(0, frame.maxY - screen.visibleFrame.maxY)
        let scale = min(maxWidth / max(frame.width, 1), maxHeight / max(frame.height, 1))
        let size = CGSize(width: frame.width * scale, height: frame.height * scale)
        let options = NCPanelOptions(side: side, xOffset: CGFloat(xOffset))
        let x = Self.base(side, width: frame.width)
            + CustomNCPanelController.xOffset(options, on: NSRect(origin: .zero, size: frame.size))
        let y = CustomNCPanelController.topInset + topOffset

        let picture = ZStack(alignment: .topLeading) {
            Rectangle().fill(ScreenPreview.wallpaper)
            Rectangle().fill(ScreenPreview.menuBar).frame(height: menuBar * scale)
            VStack(spacing: Self.rowGap * scale) {
                ForEach(0..<Self.rows, id: \.self) { _ in
                    BannerChip(width: Self.rowSize.width * scale, height: Self.rowSize.height * scale)
                }
            }
            .offset(x: x * scale, y: y * scale)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let column = CGRect(x: x, y: y, width: Self.rowSize.width, height: Self.columnHeight)
                let start = CGPoint(x: value.startLocation.x / scale, y: value.startLocation.y / scale)
                let hold = grab ?? (column.contains(start)
                    ? CGSize(width: start.x - column.minX, height: start.y - column.minY)
                    : CGSize(width: column.width / 2, height: column.height / 2))
                if grab == nil { grab = hold }
                move(left: value.location.x / scale - hold.width, top: value.location.y / scale - hold.height,
                     screen: frame.size)
            }
            .onEnded { _ in grab = nil })

        return DeviceChrome(screen: screen, screenSize: size) { picture }
    }

    /// Clamp the column to native screen margins and keep it below the native top position.
    private func move(left: CGFloat, top: CGFloat, screen size: CGSize) {
        let edge = CustomNCPanelController.rightInset
        let x = min(max(left, edge), max(edge, size.width - edge - Self.rowSize.width))
        let middle = x + Self.rowSize.width / 2
        let newSide: NCPanelSide = middle < size.width / 3 ? .left : middle < size.width * 2 / 3 ? .center : .right
        var across = (x - Self.base(newSide, width: size.width)).rounded()
        if abs(across) < Self.magnet { across = 0 }

        let limit = max(0, size.height - CustomNCPanelController.topInset - Self.columnHeight - 16)
        var down = min(max(0, top - CustomNCPanelController.topInset), limit).rounded()
        if down < Self.magnet { down = 0 }

        if newSide != side { side = newSide }
        if across != xOffset { xOffset = across }
        if down != topOffset { topOffset = down }
    }
}
