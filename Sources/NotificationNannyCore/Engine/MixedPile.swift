/// Which banners in Notification Center's shared host need NotificationNanny's own overlays.
package enum MixedPile {
    /// The host is parked and each banner drawn as an overlay when one is hidden, one wants the
    /// custom banner, or they belong in different spots: native banners only move together.
    package static func needsOverlays<Anchor: Equatable>(hidesOne: Bool,
                                                         banners: [(custom: Bool, anchor: Anchor)]) -> Bool {
        if hidesOne { return true }
        if banners.contains(where: \.custom) { return true }
        guard let first = banners.first?.anchor else { return false }
        return banners.contains { $0.anchor != first }
    }
}
