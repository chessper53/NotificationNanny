import CoreGraphics
import Testing
@testable import NotificationNannyCore

/// AX coordinates with only the parked window's bottom pixel row visible.
@Suite("NC widget placement") @MainActor
struct NCWidgetPlacementTests {
    private let builtIn = CGRect(x: 0, y: 0, width: 1710, height: 1107)

    @Test func oneScreen_bottomRowOnItsTopEdge() {
        let origin = NCPanelTakeover.drawnOffScreen(windowSize: builtIn.size, screens: [builtIn])
        #expect(origin == CGPoint(x: 0, y: -1106))
    }

    /// Aligned screen tops must not expose more than the empty bottom row.
    @Test func screenBeside_stillUnseen() {
        let dell = CGRect(x: 1710, y: 0, width: 3440, height: 1440)
        let origin = NCPanelTakeover.drawnOffScreen(windowSize: builtIn.size, screens: [builtIn, dell])
        #expect(origin == CGPoint(x: 0, y: -1106))
    }

    @Test func screenAbove_goesAboveIt() {
        let above = CGRect(x: 200, y: -1440, width: 2560, height: 1440)
        let origin = NCPanelTakeover.drawnOffScreen(windowSize: builtIn.size, screens: [builtIn, above])
        #expect(origin == CGPoint(x: 200, y: -1440 - 1106))
    }

    @Test func noScreens_nowhere() {
        #expect(NCPanelTakeover.drawnOffScreen(windowSize: builtIn.size, screens: []) == nil)
    }
}

@Suite("Widget capture blank check")
struct WidgetBlankTests {
    private func image(_ draw: (CGContext) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(c)
        return c.makeImage()!
    }

    @Test func oneColour_isBlank() {
        let gray = image { $0.setFillColor(gray: 0.3, alpha: 1); $0.fill(CGRect(x: 0, y: 0, width: 64, height: 64)) }
        #expect(WidgetCapture.isBlank(gray))
    }

    @Test func content_isNot() {
        let drawn = image {
            $0.setFillColor(gray: 0.2, alpha: 1); $0.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            $0.setFillColor(gray: 0.9, alpha: 1); $0.fill(CGRect(x: 10, y: 10, width: 30, height: 20))
        }
        #expect(!WidgetCapture.isBlank(drawn))
    }
}

@Suite("Widget capture crops")
struct WidgetCropTests {
    /// Left half one colour, right half with a shape in it, at twice the points.
    private func capture() -> CGImage {
        let c = CGContext(data: nil, width: 128, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(gray: 0.3, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 128, height: 64))
        c.setFillColor(gray: 0.9, alpha: 1)
        c.fill(CGRect(x: 80, y: 10, width: 30, height: 30))
        return c.makeImage()!
    }

    @Test func blankWidget_isLeftOut() {
        let area = CGRect(x: 100, y: 200, width: 64, height: 32)
        let rects = ["blank": CGRect(x: 100, y: 200, width: 32, height: 32),
                     "drawn": CGRect(x: 132, y: 200, width: 32, height: 32)]
        let crops = WidgetCapture.crops(of: capture(), area: area, scale: 2, rects: rects)
        #expect(Array(crops.keys) == ["drawn"])
        #expect(crops["drawn"]?.size == CGSize(width: 32, height: 32))
        #expect(crops["drawn"]?.image.width == 64)
    }
}
