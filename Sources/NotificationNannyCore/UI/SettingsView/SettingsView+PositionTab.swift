import SwiftUI
import AppKit

struct PositionTabView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var repositioner: NotificationRepositioner
    @ObservedObject private var loc = LocalizationManager.shared
    /// The exception group placed, nil for All apps; Settings shares it with the Banner tab.
    private let sharedScope: Binding<UUID?>?
    @State private var ownScope: UUID?
    private var scopeBinding: Binding<UUID?> { sharedScope ?? $ownScope }
    private var scope: UUID? { scopeBinding.wrappedValue }

    init(scope: Binding<UUID?>) {
        sharedScope = scope
    }

    /// A tab of its own, as the snapshot tests render it.
    init() {
        sharedScope = nil
    }

    private var screens: [NSScreen] { NSScreen.screens }

    private var defaultScreen: NSScreen {
        settings.resolvedTargetScreen() ?? NSScreen.main ?? screens[0]
    }

    private var defaultPlacementBinding: Binding<ScreenPlacement> {
        settings.placementBinding(for: defaultScreen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LocalizedText("Choose where banners appear. Drag the banner on the preview. It matches your real screen exactly.")
                .font(.callout)
                .foregroundStyle(Color.nannyMuted(0.55))
                .fixedSize(horizontal: false, vertical: true)

            BannerScopeBar(groupID: scopeBinding)

            if let scope, let group = settings.group(by: scope) {
                groupCard(group)
            } else {
                PositionCard(titleKey: "Default Position", screen: defaultScreen,
                             display: $settings.targetDisplayID, resolvedDisplay: settings.resolvedTargetScreen(),
                             zeroLabelKey: "Auto", placement: defaultPlacementBinding,
                             noteKey: "Every app outside an exception group shows its banners here.")
            }

            Button {
                repositioner.sendTestNotification(groupID: scope.flatMap { settings.group(by: $0)?.id })
            } label: {
                Label {
                    if let name = scope.flatMap({ settings.group(by: $0)?.name }) {
                        Text(loc.string("Send Test Notification") + " · \(name)")
                    } else {
                        LocalizedText("Send Test Notification")
                    }
                } icon: {
                    Image(systemName: "paperplane.fill")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.nannyProminent)
            .controlSize(.regular)
        }
    }

    private func groupCard(_ group: AppGroup) -> some View {
        let screen = settings.resolvedTargetScreen(forGroupID: group.id) ?? defaultScreen
        return VStack(alignment: .leading, spacing: 14) {
            PositionCard(titleKey: "Position", screen: screen,
                         display: Binding(
                            get: { settings.group(by: group.id)?.targetDisplayID ?? 0 },
                            set: { settings.setGroupTargetDisplay($0, forGroupID: group.id) }
                         ),
                         resolvedDisplay: settings.resolvedTargetScreen(forGroupID: group.id),
                         zeroLabelKey: "Default", placement: settings.placementBinding(for: group.id),
                         noteKey: "This exception group's own place, on the screen picked above. Default is the screen All apps use.")
            if group.appNames.isEmpty {
                SettingsNote("No apps in this exception group yet. Add them on the Banner tab.")
                    .padding(.leading, 2)
            }
        }
    }
}
