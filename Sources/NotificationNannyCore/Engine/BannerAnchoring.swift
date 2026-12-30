import CoreGraphics

/// Keeps a scaled banner on the edge it is placed at.
package enum BannerAnchoring {
    /// Left edge for a banner `widthDelta` wider than the native one at `x`: right placements grow
    /// leftward, centred ones both ways, left ones rightward.
    package static func anchoredX(_ x: CGFloat, widthDelta: CGFloat, position: NotificationPosition) -> CGFloat {
        switch position {
        case .topRight, .middleRight, .bottomRight:    return x - widthDelta
        case .topCenter, .middleCenter, .bottomCenter: return x - widthDelta / 2
        default:                                        return x
        }
    }
}
