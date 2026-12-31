import Testing
@testable import NotificationNannyCore

@Suite("Mixed banner piles")
struct MixedPileTests {
    @Test func nativeBannersInOneSpot_stayNative() {
        #expect(!MixedPile.needsOverlays(hidesOne: false, banners: [(false, "topRight"), (false, "topRight")]))
        #expect(!MixedPile.needsOverlays(hidesOne: false, banners: [(custom: Bool, anchor: String)]()))
    }

    @Test func oneCustomBanner_drawsTheWholeHostAsOverlays() {
        // A native banner arriving next to custom ones must not pull them into its corner.
        #expect(MixedPile.needsOverlays(hidesOne: false, banners: [(false, "bottomRight"), (true, "topCenter")]))
        #expect(MixedPile.needsOverlays(hidesOne: false, banners: [(true, "topCenter"), (false, "bottomRight")]))
    }

    @Test func nativeBannersInDifferentSpots_needOverlays() {
        #expect(MixedPile.needsOverlays(hidesOne: false, banners: [(false, "topLeft"), (false, "bottomRight")]))
    }

    @Test func aHiddenBanner_parksTheHost() {
        #expect(MixedPile.needsOverlays(hidesOne: true, banners: [(false, "topRight")]))
    }

    /// An expired banner still listed beside a live one would show again with the native host.
    @Test func anExpiredBannerBesideALiveOne_parksTheHost() {
        #expect(MixedPile.hidesSome(hiddenByGroup: false, retired: 1, live: 1))
        #expect(!MixedPile.hidesSome(hiddenByGroup: false, retired: 2, live: 0))
        #expect(!MixedPile.hidesSome(hiddenByGroup: false, retired: 0, live: 3))
        #expect(MixedPile.hidesSome(hiddenByGroup: true, retired: 0, live: 1))
    }
}
