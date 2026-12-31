import AppKit
import Foundation
import Testing
@testable import NotificationNannyCore

@Suite("Banner pile geometry") @MainActor
struct BannerPileGeometryTests {

    private let frame = CGRect(x: 0, y: 25, width: 1000, height: 700)   // AX coords, below a menu bar
    private let banner = CGSize(width: 344, height: 58)

    // MARK: Clamp

    @Test func clamp_leavesARectThatFits() {
        let p = CGPoint(x: 100, y: 200)
        #expect(NotificationPosition.clamp(p, size: banner, into: frame) == p)
    }

    @Test func clamp_pastTheBottom_movesUpJustEnough() {
        let p = NotificationPosition.clamp(CGPoint(x: 100, y: 700), size: banner, into: frame)
        #expect(p.y == frame.maxY - banner.height)
        #expect(p.x == 100)
    }

    @Test func clamp_pastTheRight_movesLeftJustEnough() {
        let p = NotificationPosition.clamp(CGPoint(x: 900, y: 100), size: banner, into: frame)
        #expect(p.x == frame.maxX - banner.width)
    }

    @Test func clamp_aboveTheTop_movesDown() {
        let p = NotificationPosition.clamp(CGPoint(x: 100, y: -40), size: banner, into: frame)
        #expect(p.y == frame.minY)
    }

    /// A pile taller than the screen keeps its top, the newest banner, in view.
    @Test func clamp_tallerThanTheFrame_keepsTheTop() {
        let tall = CGSize(width: 344, height: 900)
        let p = NotificationPosition.clamp(CGPoint(x: 100, y: 300), size: tall, into: frame)
        #expect(p.y == frame.minY)
    }

    // MARK: axStackOrigin

    /// Bottom positions place the pile's bottom where a single banner's bottom
    /// would be, so it grows upward.
    @Test func bottomPositions_growUpward() throws {
        let screen = try #require(NSScreen.main)
        for pos: NotificationPosition in [.bottomLeft, .bottomCenter, .bottomRight] {
            let one = pos.axOrigin(forWindowSize: banner, screen: screen, xOffset: 0, yOffset: 0)
            let pile = CGSize(width: banner.width, height: 3 * banner.height + 12)
            let o = pos.axStackOrigin(stackSize: pile, screen: screen, xOffset: 0, yOffset: 0)
            #expect(o.y + pile.height == one.y + banner.height, "bottom edge stays for \(pos)")
            #expect(o.y < one.y, "pile grows upward for \(pos)")
        }
    }

    /// Top positions keep the first banner where it always was; the pile grows down.
    @Test func topPositions_keepTheFirstBannerInPlace() throws {
        let screen = try #require(NSScreen.main)
        for pos: NotificationPosition in [.topLeft, .topCenter, .topRight] {
            let one = pos.axOrigin(forWindowSize: banner, screen: screen, xOffset: 0, yOffset: 0)
            let pile = CGSize(width: banner.width, height: 3 * banner.height + 12)
            #expect(pos.axStackOrigin(stackSize: pile, screen: screen, xOffset: 0, yOffset: 0).y == one.y)
        }
    }

    /// Offsets remain within the 8 point inset, so clamping should not change single banner
    /// placement.
    @Test func singleBanner_unchangedWhenOnScreen() throws {
        let screen = try #require(NSScreen.main)
        for pos in NotificationPosition.allCases {
            for (x, y) in [(-5.0, -5.0), (5, 5)] as [(CGFloat, CGFloat)] {
                let one = pos.axOrigin(forWindowSize: banner, screen: screen, xOffset: x, yOffset: y)
                #expect(pos.axStackOrigin(stackSize: banner, screen: screen, xOffset: x, yOffset: y) == one, "\(pos) (\(x),\(y))")
            }
        }
    }

    @Test func offsets_neverPushThePileOffScreen() throws {
        let screen = try #require(NSScreen.main)
        let visible = NotificationPosition.axVisibleFrame(of: screen)
        let pile = CGSize(width: banner.width, height: 4 * banner.height + 18)
        for pos in NotificationPosition.allCases {
            for (x, y) in [(0.0, -205.0), (0, 400), (0, -4000), (3000, 0), (-3000, 0)] as [(CGFloat, CGFloat)] {
                let o = pos.axStackOrigin(stackSize: pile, screen: screen, xOffset: x, yOffset: y)
                let rect = CGRect(origin: o, size: pile)
                #expect(visible.insetBy(dx: -0.5, dy: -0.5).contains(rect), "\(pos) offset (\(x),\(y)) → \(rect)")
            }
        }
    }

    @Test func axVisibleFrame_isInsideTheScreen() throws {
        let screen = try #require(NSScreen.main)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let full = CGRect(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY,
                          width: screen.frame.width, height: screen.frame.height)
        #expect(full.contains(NotificationPosition.axVisibleFrame(of: screen)))
    }

    /// Five 180 pt cards and 8 pt gaps in 700 pt: with the newest at the bottom, the bottom stays in
    /// view, so the newest card isn't pushed below the display.
    @Test func oversizedPile_keepsItsNewestEndInView() {
        let frame = CGRect(x: 0, y: 25, width: 1512, height: 700)
        let pile = CGSize(width: 344, height: 5 * 180 + 4 * 8)
        let newestTop = NotificationPosition.clamp(CGPoint(x: 1150, y: 25), size: pile, into: frame)
        #expect(newestTop.y == frame.minY)
        let newestBottom = NotificationPosition.clamp(CGPoint(x: 1150, y: 25), size: pile, into: frame, keepingBottom: true)
        #expect(newestBottom.y + pile.height == frame.maxY)
        // A pile that fits is clamped as before either way.
        let small = CGSize(width: 344, height: 300)
        #expect(NotificationPosition.clamp(CGPoint(x: 1150, y: 600), size: small, into: frame, keepingBottom: true).y
                == frame.maxY - small.height)
    }

    // MARK: Clear All

    /// The pill sits on the side away from the pile's screen edge, lined up with the pile.
    @Test func clearAll_sitsOnThePilesOpenSide() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 950)
        let pile = CGRect(x: 1000, y: 40, width: 344, height: 200)
        let size = CGSize(width: 80, height: 24)
        let below = PileClearButtons.origin(of: size, beside: pile, position: .topRight, gap: 8, within: screen)
        #expect(below == CGPoint(x: 1264, y: 248))
        let above = PileClearButtons.origin(of: size, beside: pile, position: .bottomLeft, gap: 8, within: screen)
        #expect(above == CGPoint(x: 1000, y: 8))
        let centered = PileClearButtons.origin(of: size, beside: pile, position: .middleCenter, gap: 8, within: screen)
        #expect(centered == CGPoint(x: 1132, y: 248))
    }

    /// A pile that fills its side of the screen gets the pill on the other side, and a pile that
    /// fills the whole screen keeps it on screen, over its own edge.
    @Test func clearAll_neverLeavesTheScreen() {
        let screen = CGRect(x: 0, y: 25, width: 1512, height: 900)
        let size = CGSize(width: 80, height: 24)
        let tallTop = CGRect(x: 1150, y: 300, width: 344, height: 620)
        #expect(PileClearButtons.origin(of: size, beside: tallTop, position: .topRight, gap: 8, within: screen).y == 268)
        let tallBottom = CGRect(x: 10, y: 30, width: 344, height: 600)
        #expect(PileClearButtons.origin(of: size, beside: tallBottom, position: .bottomLeft, gap: 8, within: screen).y == 638)
        let full = CGRect(x: 1150, y: 25, width: 344, height: 900)
        let clamped = PileClearButtons.origin(of: size, beside: full, position: .topRight, gap: 8, within: screen)
        #expect(screen.contains(CGRect(origin: clamped, size: size)))
        let offRight = CGRect(x: 1490, y: 40, width: 344, height: 200)
        let inside = PileClearButtons.origin(of: size, beside: offRight, position: .topRight, gap: 8, within: screen)
        #expect(inside.x + size.width <= screen.maxX)
    }
}
