import AppKit

/// The amber dot on the menu bar bell while an update is known. The bell stays a template image
/// with a ring cut out of it, so it keeps following the menu bar's tint, and the dot is a separate
/// view on top, so it stays amber.
package enum UpdateDot {
    package static let diameter: CGFloat = 7
    package static let ring: CGFloat = 1.5

    /// The dot's centre in a glyph of this size, from the top left: the bell's top right corner.
    package static func center(in size: NSSize) -> CGPoint {
        CGPoint(x: size.width * 0.8, y: size.height * 0.2)
    }

    /// The glyph with a transparent circle where the dot and its ring go, still a template.
    package static func cutOut(_ glyph: NSImage) -> NSImage {
        let size = glyph.size
        let image = NSImage(size: size, flipped: true) { rect in
            glyph.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                       respectFlipped: true, hints: nil)
            guard let context = NSGraphicsContext.current?.cgContext else { return true }
            let c = center(in: size)
            let r = diameter / 2 + ring
            context.setBlendMode(.clear)
            context.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = glyph.accessibilityDescription
        return image
    }

    /// Where the dot sits relative to the centre of a button that centres a glyph of this size,
    /// in Auto Layout terms (positive y is down).
    package static func offsetFromButtonCenter(glyphSize: NSSize) -> CGVector {
        let c = center(in: glyphSize)
        return CGVector(dx: c.x - glyphSize.width / 2, dy: c.y - glyphSize.height / 2)
    }

    /// The small dot beside the menu's update row.
    package static func menuImage() -> NSImage {
        let side: CGFloat = 8
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.nannyAmber.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// The amber dot itself. Clicks go through to the status item button.
package final class UpdateDotView: NSView {
    package init() {
        super.init(frame: NSRect(x: 0, y: 0, width: UpdateDot.diameter, height: UpdateDot.diameter))
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { nil }

    package override var intrinsicContentSize: NSSize {
        NSSize(width: UpdateDot.diameter, height: UpdateDot.diameter)
    }

    package override func draw(_ dirtyRect: NSRect) {
        NSColor.nannyAmber.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }

    package override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
