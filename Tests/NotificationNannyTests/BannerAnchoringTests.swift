import CoreGraphics
import Testing
@testable import NotificationNannyCore

@Suite("Banner anchoring")
struct BannerAnchoringTests {

    @Test(arguments: [NotificationPosition.topRight, .middleRight, .bottomRight])
    func right_growsLeftByTheWholeDelta(_ position: NotificationPosition) {
        #expect(BannerAnchoring.anchoredX(1000, widthDelta: 40, position: position) == 960)
    }

    @Test(arguments: [NotificationPosition.topCenter, .middleCenter, .bottomCenter])
    func center_growsBothWays(_ position: NotificationPosition) {
        #expect(BannerAnchoring.anchoredX(1000, widthDelta: 40, position: position) == 980)
    }

    @Test(arguments: [NotificationPosition.topLeft, .middleLeft, .bottomLeft])
    func left_keepsItsEdge(_ position: NotificationPosition) {
        #expect(BannerAnchoring.anchoredX(1000, widthDelta: 40, position: position) == 1000)
    }

    @Test func smallerBanner_movesTowardItsEdge() {
        #expect(BannerAnchoring.anchoredX(1000, widthDelta: -40, position: .topRight) == 1040)
        #expect(BannerAnchoring.anchoredX(1000, widthDelta: -40, position: .bottomCenter) == 1020)
    }
}
