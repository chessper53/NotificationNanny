import AppKit
import Testing
@testable import NotificationNannyCore

/// Edge banners can report AX heights far beyond their content, up to the whole screen; the overlay
/// keeps the native height only while its own content could fill it.
@Suite("Banner overlay height") @MainActor
struct BannerOverlayHeightTests {

    private let width: CGFloat = 372
    private let edge = BannerContent(appName: "Microsoft Edge", title: "Inbox",
                                     subtitle: "outlook.office.com",
                                     body: "A message body long enough to wrap onto a second line of the banner",
                                     appIcon: nil)

    private func fitted(_ content: BannerContent) -> CGFloat {
        BannerCard.fittingHeight(of: content, width: width)
    }

    // MARK: Rule

    @Test func nativeHeightNearTheContent_isKept() {
        #expect(NotificationRepositioner.overlayHeight(reading: 96, contentHeight: 90) == 96)
    }

    @Test func nativeHeightBelowTheContent_growsToTheContent() {
        #expect(NotificationRepositioner.overlayHeight(reading: 80, contentHeight: 90) == 90)
        #expect(NotificationRepositioner.overlayHeight(reading: 0, contentHeight: 90) == 90)
    }

    @Test func nativeHeightFarBeyondTheContent_fallsBackToTheContent() {
        // Runaway readings: a few times the card's text, up to a full 2160 pt screen.
        for reading: CGFloat in [193, 400, 2160] {
            #expect(NotificationRepositioner.overlayHeight(reading: reading, contentHeight: 90) == 90)
        }
    }

    @Test func withoutContent_onlyHostSizedReadingsAreRejected() {
        #expect(NotificationRepositioner.overlayHeight(reading: 180, contentHeight: nil) == 180)
        #expect(NotificationRepositioner.overlayHeight(reading: 2160, contentHeight: nil) == 100)
        #expect(NotificationRepositioner.overlayHeight(reading: 0, contentHeight: nil) == 100)
    }

    // MARK: Measured content

    @Test func ordinaryBanner_fitsANativeBannerHeight() {
        let h = fitted(edge)
        #expect(h > 58 && h < 140)
    }

    /// Body text is limited to three lines, so long text cannot justify a tall card.
    @Test func longBody_staysBounded() {
        let long = BannerContent(appName: "Microsoft Edge", title: "Inbox",
                                 body: String(repeating: "Lorem ipsum dolor sit amet. ", count: 40), appIcon: nil)
        #expect(fitted(long) < 160)
    }

    /// Expanded actions and an open reply belong to the content, so their native height is kept.
    @Test func expandedBanner_keepsItsActionsHeight() {
        var expanded = edge
        expanded.actions = ["Reply", "Archive", "Mark as Read"]
        expanded.expanded = true
        expanded.reply = ""
        let collapsedHeight = fitted(edge)
        let expandedHeight = fitted(expanded)
        #expect(expandedHeight > collapsedHeight + 3 * 28)
        #expect(NotificationRepositioner.overlayHeight(reading: expandedHeight, contentHeight: expandedHeight)
                == expandedHeight)
    }
}
