import AppKit
import CoreGraphics
import Foundation
import SwiftUI

package enum BannerMode: String, Codable {
    /// Forces the native banner, ignoring custom scale.
    case native
    /// Forces the custom overlay even at scale 1.
    case custom
}

package enum BannerRedaction: String, Codable { case blur, clear }

/// An optional RGB color stored as one value, in extended sRGB: the same numbers as sRGB inside
/// its range, and beyond it for the more vivid colors of wide gamut displays.
package struct BannerTint: Codable, Equatable {
    package var r: Double
    package var g: Double
    package var b: Double
    /// How much of the color a background shows over the glass; 1 is exactly the color. Text
    /// colors ignore it.
    package var strength: Double

    /// The least strength Settings offers, so a tint never disappears completely.
    package static let minimumStrength = 0.2
    /// How strongly a preset swatch starts: enough glass shows through that it still reads as a
    /// banner. The custom picker starts at exactly the color picked.
    package static let presetStrength = 0.6

    /// The strength a newly picked color starts at. Moving between presets, or between custom
    /// colors, keeps the strength already chosen; switching from one kind to the other starts over.
    package static func strength(pickingPreset: Bool, previous: BannerTint?, previousWasPreset: Bool) -> Double {
        if let previous, previousWasPreset == pickingPreset { return previous.strength }
        return pickingPreset ? presetStrength : 1
    }

    /// How strongly banners showed a color before strength existed, so colors saved then look
    /// the same after updating.
    package static let legacyStrength = 0.55 * 0.45
    /// Wide enough for any color a display shows; values outside are refused or clamped.
    package static let componentRange: ClosedRange<Double> = -1...2

    package init(r: Double, g: Double, b: Double, strength: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.strength = strength
    }

    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        r = try c.decode(Double.self, forKey: .r)
        g = try c.decode(Double.self, forKey: .g)
        b = try c.decode(Double.self, forKey: .b)
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? Self.legacyStrength
    }

    /// A color's components, as stored.
    package init(_ color: Color, strength: Double = 1) {
        let c = NSColor(color).usingColorSpace(.extendedSRGB) ?? .black
        func clamped(_ v: CGFloat) -> Double { min(max(Double(v), Self.componentRange.lowerBound), Self.componentRange.upperBound) }
        self.init(r: clamped(c.redComponent), g: clamped(c.greenComponent), b: clamped(c.blueComponent), strength: strength)
    }

    package var color: Color { Self.color(r: r, g: g, b: b) }

    package static func color(r: Double, g: Double, b: Double) -> Color {
        Color(nsColor: NSColor(colorSpace: .extendedSRGB, components: [r, g, b, 1].map { CGFloat($0) }, count: 4))
    }

    /// The color at its strength, as a banner background paints it.
    package var background: Color { color.opacity(strength) }
}

struct AppGroup: Identifiable, Codable, Equatable, NotificationMatchingGroup {
    var id: UUID
    var name: String
    var appNames: [String]
    var placement: ScreenPlacement
    var targetDisplayID: CGDirectDisplayID
    /// Stable display key paired with targetDisplayID so overrides survive numeric ID reassignment.
    /// Nil means automatic selection or legacy data.
    var targetDisplayUUID: String?
    /// nil means inherit the global banner scale from AppSettings.
    var bannerScale: Double?
    /// nil means derive from the effective scale (custom if scale != 1.0, native otherwise).
    var bannerMode: BannerMode?
    /// nil means inherit the global banner color from AppSettings.
    var bannerTint: BannerTint?
    /// nil means inherit the global banner animation from AppSettings.
    var bannerAnimation: BannerAnimation?
    var bannerRedaction: BannerRedaction?
    /// Words that narrow the group to notifications containing one; nil matches by app alone.
    /// See GroupMatcher.
    var keywords: [String]?
    /// Keeps matching banners off screen; they stay in Notification Center. nil shows them.
    var hidesBanners: Bool?
    /// Hiding needs keywords; for a whole app, macOS's own None alert style does it. A saved
    /// value stays and applies again when keywords come back.
    var hidesItsBanners: Bool { hidesBanners == true && GroupMatcher.hasKeywords(self) }

    var hasBannerColor: Bool { bannerTint != nil }

    init(id: UUID = UUID(), name: String, appNames: [String] = [],
         placement: ScreenPlacement = .default, targetDisplayID: CGDirectDisplayID = 0,
         targetDisplayUUID: String? = nil,
         bannerScale: Double? = nil, bannerMode: BannerMode? = nil,
         bannerTint: BannerTint? = nil, bannerAnimation: BannerAnimation? = nil,
         bannerRedaction: BannerRedaction? = nil,
         keywords: [String]? = nil, hidesBanners: Bool? = nil) {
        self.id = id
        self.name = name
        self.appNames = appNames
        self.placement = placement
        self.targetDisplayID = targetDisplayID
        self.targetDisplayUUID = targetDisplayUUID
        self.bannerScale = bannerScale
        self.bannerMode = bannerMode
        self.bannerTint = bannerTint
        self.bannerAnimation = bannerAnimation
        self.bannerRedaction = bannerRedaction
        self.keywords = keywords
        self.hidesBanners = hidesBanners
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, appNames, placement, targetDisplayID, targetDisplayUUID
        case bannerScale, bannerMode, bannerTint, bannerAnimation, bannerRedaction
        case keywords, hidesBanners
        // Decode only: migrate legacy RGB keys.
        case bannerColorR, bannerColorG, bannerColorB
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id              = try c.decode(UUID.self, forKey: .id)
        name            = try c.decode(String.self, forKey: .name)
        appNames        = try c.decode([String].self, forKey: .appNames)
        placement       = try c.decode(ScreenPlacement.self, forKey: .placement)
        targetDisplayID = try c.decodeIfPresent(CGDirectDisplayID.self, forKey: .targetDisplayID) ?? 0
        targetDisplayUUID = try c.decodeIfPresent(String.self, forKey: .targetDisplayUUID)
        bannerScale     = try c.decodeIfPresent(Double.self, forKey: .bannerScale)
        bannerMode      = try c.decodeIfPresent(BannerMode.self, forKey: .bannerMode)
        bannerAnimation = try c.decodeIfPresent(BannerAnimation.self, forKey: .bannerAnimation)
        bannerRedaction = try c.decodeIfPresent(BannerRedaction.self, forKey: .bannerRedaction)
        keywords        = try c.decodeIfPresent([String].self, forKey: .keywords)
        hidesBanners    = try c.decodeIfPresent(Bool.self, forKey: .hidesBanners)
        if let tint = try c.decodeIfPresent(BannerTint.self, forKey: .bannerTint) {
            bannerTint = tint
        } else if let r = try c.decodeIfPresent(Double.self, forKey: .bannerColorR),
                  let g = try c.decodeIfPresent(Double.self, forKey: .bannerColorG),
                  let b = try c.decodeIfPresent(Double.self, forKey: .bannerColorB) {
            bannerTint = BannerTint(r: r, g: g, b: b, strength: BannerTint.legacyStrength)
        } else {
            bannerTint = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id,              forKey: .id)
        try c.encode(name,            forKey: .name)
        try c.encode(appNames,        forKey: .appNames)
        try c.encode(placement,       forKey: .placement)
        try c.encode(targetDisplayID, forKey: .targetDisplayID)
        try c.encodeIfPresent(targetDisplayUUID, forKey: .targetDisplayUUID)
        try c.encodeIfPresent(bannerScale, forKey: .bannerScale)
        try c.encodeIfPresent(bannerMode,  forKey: .bannerMode)
        try c.encodeIfPresent(bannerTint,  forKey: .bannerTint)
        try c.encodeIfPresent(bannerAnimation, forKey: .bannerAnimation)
        try c.encodeIfPresent(bannerRedaction, forKey: .bannerRedaction)
        try c.encodeIfPresent(keywords, forKey: .keywords)
        try c.encodeIfPresent(hidesBanners, forKey: .hidesBanners)
    }
}
