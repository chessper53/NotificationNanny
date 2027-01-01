import AppKit
import Combine
import SwiftUI

@MainActor
package protocol NotificationSettingsProviding: AnyObject {
    var isEnabled: Bool { get }
    var isActive: Bool { get }
    var pauseWhileStreaming: Bool { get }
    var avoidNCPanel: Bool { get }
    var customNotificationCenter: Bool { get }
    var customNotificationCenterWidgets: Bool { get }
    var customNotificationCenterCover: Bool { get }
    var customNotificationCenterAppFilter: Bool { get }
    var customNotificationCenterAnimation: BannerAnimation { get }
    var customNotificationCenterScale: Double { get }
    var customNotificationCenterSide: NCPanelSide { get }
    var customNotificationCenterDisplayID: CGDirectDisplayID { get }
    var customNotificationCenterTopOffset: Double { get }
    var customNotificationCenterXOffset: Double { get }
    var customNotificationCenterOwnBackground: Bool { get }
    var customNotificationCenterTint: BannerTint? { get }
    var customNotificationCenterOwnText: Bool { get }
    var customNotificationCenterTextTint: BannerTint? { get }
    var protectDesktopWidgets: Bool { get }
    var followActiveScreen: Bool { get }
    var holdWhileAsleep: Bool { get }
    var redactBannerContent: Bool { get }
    var pruneOldNotifications: Bool { get }
    var selfCheckAfterUpdates: Bool { get }
    func effectiveBannerRedaction(for appName: String?) -> Bool
    func effectiveBannerRedaction(forGroupID groupID: UUID?) -> Bool
    var newestBannerAtBottom: Bool { get }
    var targetDisplayID: CGDirectDisplayID { get }
    func resolvedTargetScreen() -> NSScreen?
    func resolvedTargetScreen(for appName: String?) -> NSScreen?
    func resolvedTargetScreen(forGroupID groupID: UUID?) -> NSScreen?
    var autoDismissSeconds: Double { get }
    var bannerScale: Double { get }
    var bannerColor: Color { get }
    func effectiveBannerColor(for appName: String?) -> Color
    /// The tint of the exception group the app is in, if that group has one of its own.
    func groupTint(for appName: String) -> Color?
    func effectiveBannerColor(forGroupID groupID: UUID?) -> Color
    var effectiveBannerTextColor: Color? { get }
    var settingsDidChange: AnyPublisher<Void, Never> { get }
    func placement(for appName: String?, screen: NSScreen) -> ScreenPlacement
    func placement(forGroupID groupID: UUID?, screen: NSScreen) -> ScreenPlacement
    /// The exception group for a banner, by its app and text; see GroupMatcher. `text` is read
    /// only when a group with keywords could take the app.
    func groupID(forApp appName: String?, text: () -> NotificationText?) -> UUID?
    func hidesBanners(forGroupID groupID: UUID?) -> Bool
    /// Skips reading banner text for hiding when no group hides anything.
    var hidesAnyBanners: Bool { get }
    func targetDisplay(for appName: String?) -> CGDirectDisplayID
    func targetDisplay(forGroupID groupID: UUID?) -> CGDirectDisplayID
    func recordAppName(_ name: String)
    /// What a notification from the app plays besides macOS's own sound, if anything.
    func notificationSound(for appName: String) -> (sound: String, volume: Double)?
    func notificationSound(forApp appName: String,
                           text: () -> NotificationText?) -> (sound: String, volume: Double)?
    var playsAnySound: Bool { get }
    func effectiveBannerScale(for appName: String?) -> Double
    func effectiveBannerScale(forGroupID groupID: UUID?) -> Double
    func effectiveBannerMode(for appName: String?) -> BannerMode?
    func effectiveBannerMode(forGroupID groupID: UUID?) -> BannerMode?
    func shouldUseCustomBanner(for appName: String?) -> Bool
    func shouldUseCustomBanner(forGroupID groupID: UUID?) -> Bool
    var bannerAnimation: BannerAnimation { get }
    func effectiveBannerAnimation(for appName: String?) -> BannerAnimation
    func effectiveBannerAnimation(forGroupID groupID: UUID?) -> BannerAnimation
}
