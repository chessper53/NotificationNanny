import SwiftUI
import AppKit

/// Banner scope selection: All apps, exception groups, and a new group action.
struct BannerScopeBar: View {
    /// nil for All apps.
    @Binding var groupID: UUID?

    @EnvironmentObject var settings: AppSettings

    var body: some View {
        GroupScopeBar(selection: $groupID, allTitleKey: "All apps",
                      groups: settings.appGroups.map {
                          .init(id: $0.id, name: $0.name, matchesKeywords: GroupMatcher.hasKeywords($0),
                                hidesBanners: $0.hidesItsBanners)
                      },
                      newTitleKey: "New exception group",
                      deleteHelpKey: "Delete exception group",
                      emptyNoteKey: "Want different settings for some apps? Make an exception group of them, and pick what's different.",
                      onCreate: { settings.addGroup(name: $0) },
                      onDelete: { settings.deleteGroup($0) })
    }
}

/// Group appearance cards; nil overrides follow All apps. The group's position is on the
/// Position tab.
struct BannerGroupEditor: View {
    let groupID: UUID

    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var repositioner: NotificationRepositioner
    @ObservedObject private var loc = LocalizationManager.shared
    @State private var previewReplay = 0

    private var group: AppGroup? { settings.group(by: groupID) }

    var body: some View {
        if let group {
            VStack(alignment: .leading, spacing: 14) {
                appsCard(group)
                GroupKeywordsCard(keywords: group.keywords, hasApps: !group.appNames.isEmpty) { words in
                    settings.setKeywords(words, forGroup: groupID)
                }
                // Only text can say which banners to hide; macOS hides a whole app's itself.
                if GroupMatcher.hasKeywords(group) { hideCard(group) }
                // A hidden banner shows nothing, so the cards about its look are left out.
                if !group.hidesItsBanners {
                    scaleCard(group)
                    backgroundCard(group)
                    animationCard(group)
                    redactionCard(group)
                }

                Button { repositioner.sendTestNotification(groupID: group.id) } label: {
                    Label {
                        Text(loc.string("Send Test Notification") + " · \(group.name)")
                    } icon: {
                        Image(systemName: "paperplane.fill")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.nannyProminent).controlSize(.regular)
            }
        }
    }

    private func hideCard(_ group: AppGroup) -> some View {
        SettingsCard {
            SettingsToggleRow("Hide banners", isOn: Binding(
                get: { settings.group(by: group.id)?.hidesBanners == true },
                // Off is stored as no value, as groups saved before this setting have.
                set: { on in update { $0.hidesBanners = on ? true : nil } }
            ), detail: "Matching notifications don't show a banner. They still go to Notification Center.")
        }
    }

    // MARK: Looks

    private func scaleCard(_ group: AppGroup) -> some View {
        SettingsCard {
            SettingsCardHeader("Scale")
            HStack(spacing: 10) {
                FollowChip(titleKey: "Same as All apps", selected: group.bannerScale == nil) {
                    update { $0.bannerScale = nil }
                }
                SettingsScaleSlider(value: Binding(
                    get: { settings.group(by: group.id)?.bannerScale ?? settings.bannerScale },
                    set: { v in update { $0.bannerScale = v } }
                ), range: 0.5...2.5)
            }
        }
    }

    private func backgroundCard(_ group: AppGroup) -> some View {
        SettingsCard {
            SettingsCardHeader("Background Color")
            ColorSwatchRow(isDefault: false, current: group.bannerTint?.color, showsDefault: false,
                           onPickPreset: { color in
                               update { $0.bannerTint = SettingsColors.background(color, preset: true, previous: $0.bannerTint) }
                           },
                           onDefault: {},
                           onPick: { color in
                               update { $0.bannerTint = SettingsColors.background(color, preset: false, previous: $0.bannerTint) }
                           }) {
                FollowChip(titleKey: "Same as All apps", selected: group.bannerTint == nil) {
                    update { $0.bannerTint = nil }
                }
            }
            if let tint = group.bannerTint {
                TintStrengthSlider(color: tint.color, value: Binding(
                    get: { settings.group(by: group.id)?.bannerTint?.strength ?? tint.strength },
                    set: { v in update { $0.bannerTint?.strength = v } }
                ))
            }
        }
    }

    private func animationCard(_ group: AppGroup) -> some View {
        let effective = group.bannerAnimation ?? settings.bannerAnimation
        let tint = settings.effectiveBannerColor(forGroupID: group.id)
        return SettingsCard {
            SettingsCardHeader(titleKey: "Animation") {
                CardActionButton.replay { previewReplay &+= 1 }
            }
            AnimationPreviewPane(animation: effective, replay: previewReplay, tint: tint,
                                 textColor: settings.effectiveBannerTextColor)
                .animationPreviewWell { previewReplay &+= 1 }
            FollowChip(titleKey: "Same as All apps", selected: group.bannerAnimation == nil) {
                update { $0.bannerAnimation = nil }
                previewReplay &+= 1
            }
            AnimationChipGrid(selected: group.bannerAnimation) { anim in
                update { $0.bannerAnimation = anim }
                previewReplay &+= 1
            }
        }
    }

    private func redactionCard(_ group: AppGroup) -> some View {
        SettingsCard {
            SettingsCardHeader("Blur Text")
            HStack {
                FollowChip(titleKey: "Same as All apps", selected: group.bannerRedaction == nil) {
                    update { $0.bannerRedaction = nil }
                }
                FollowChip(titleKey: "Always blur", selected: group.bannerRedaction == .blur) {
                    update { $0.bannerRedaction = .blur }
                }
                FollowChip(titleKey: "Never blur", selected: group.bannerRedaction == .clear) {
                    update { $0.bannerRedaction = .clear }
                }
            }
        }
    }

    /// Assign the edited group once so observers never see partially applied changes.
    private func update(_ mutate: (inout AppGroup) -> Void) {
        guard let i = settings.appGroups.firstIndex(where: { $0.id == groupID }) else { return }
        var updated = settings.appGroups
        mutate(&updated[i])
        settings.appGroups = updated
    }

    // MARK: Apps

    private func appsCard(_ group: AppGroup) -> some View {
        GroupAppPicker(assigned: group.appNames, knownApps: settings.knownAppNames,
                       // A keyword group takes an app without moving it out of its other group.
                       owner: { GroupMatcher.hasKeywords(group) ? nil : settings.group(for: $0)?.name },
                       noteKey: "Apps in an exception group use its settings below instead of All apps', and its own place on the Position tab. An app is in one exception group at most.",
                       onAdd: { settings.addApp($0, toGroup: group.id) },
                       onRemove: { settings.removeApp($0, fromGroup: group.id) })
    }
}
