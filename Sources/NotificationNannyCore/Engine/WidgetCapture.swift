import AppKit
@preconcurrency import ScreenCaptureKit

/// Captures native panel widgets for the custom panel. Requires Screen Recording.
/// Keep part of the host on screen so widgets continue rendering; see NCPanelTakeover.
@MainActor
final class WidgetCapture {
    /// Captures rectangles in points from the native window's top left corner; blank crops are
    /// left out, so a caller never replaces a good picture with one.
    func capture(windowID: CGWindowID, rects: [String: CGRect]) async -> [String: NSImage] {
        guard !rects.isEmpty else { return [:] }
        // Reuse the window lookup until a capture fails; a blank result is no reason to list
        // every window again.
        if let cached, cached.windowID == windowID, let images = await capture(cached, rects: rects) {
            return images
        }
        cached = nil
        guard let window = await Self.lookUp(windowID) else { return [:] }
        cached = window
        return await capture(window, rects: rects) ?? [:]
    }

    private var cached: SCWindow?

    /// Tries the shorter list of windows on screen before every window.
    private static func lookUp(_ windowID: CGWindowID) async -> SCWindow? {
        for onScreenOnly in [true, false] {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: onScreenOnly)
            else { continue }
            if let window = content.windows.first(where: { $0.windowID == windowID }) { return window }
        }
        return nil
    }

    /// Reject nearly uniform captures taken while a window moves or a widget redraws.
    nonisolated static func isBlank(_ image: CGImage) -> Bool {
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        // Draw within the buffer's lifetime; the pointer passed to CGContext must remain valid
        // until drawing ends.
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return false }
        // Split the calculation to keep type checking fast across compiler versions.
        var lowest = Int.max
        var highest = Int.min
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let red = Int(pixels[i])
            let green = Int(pixels[i + 1])
            let blue = Int(pixels[i + 2])
            let sum: Int = red + green + blue
            lowest = min(lowest, sum)
            highest = max(highest, sum)
        }
        return highest - lowest < 12
    }

    /// One widget's part of a capture, with its size in points.
    struct Crop: @unchecked Sendable {
        let image: CGImage
        let size: CGSize
    }

    /// Cuts each widget out of the capture and drops blank ones; pure image work, safe off the
    /// main thread.
    nonisolated static func crops(of image: CGImage, area: CGRect, scale: CGFloat,
                                  rects: [String: CGRect]) -> [String: Crop] {
        var result: [String: Crop] = [:]
        for (id, rect) in rects {
            let pixels = CGRect(x: (rect.minX - area.minX) * scale, y: (rect.minY - area.minY) * scale,
                                width: rect.width * scale, height: rect.height * scale).integral
            guard let part = image.cropping(to: pixels), !isBlank(part) else { continue }
            result[id] = Crop(image: part, size: rect.size)
        }
        return result
    }

    /// Nil when ScreenCaptureKit failed, so the window is looked up again.
    private func capture(_ window: SCWindow, rects: [String: CGRect]) async -> [String: NSImage]? {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        // Capture the widget bounds only; the fullscreen host is much larger.
        let area = rects.values.dropFirst().reduce(rects.values.first!) { $0.union($1) }.integral
        let config = SCStreamConfiguration()
        config.sourceRect = area
        config.width = Int(area.width * scale)
        config.height = Int(area.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        else { return nil }
        let shot = Crop(image: image, size: area.size)
        let crops = await Task.detached(priority: .userInitiated) {
            Self.crops(of: shot.image, area: area, scale: scale, rects: rects)
        }.value
        return crops.mapValues { NSImage(cgImage: $0.image, size: $0.size) }
    }
}
