import CoreGraphics
import Testing
@testable import NotificationNannyCore

@Suite("NC widget picture cache")
struct NCWidgetCacheTests {
    private let small = CGRect(x: 16, y: 400, width: 158, height: 158)
    private let medium = CGRect(x: 16, y: 400, width: 344, height: 158)

    private func slot(_ id: String, _ frame: CGRect) -> NCWidgetSlot { NCWidgetSlot(id: id, frame: frame) }

    @Test func storedPicture_comesBackAtItsSize() {
        var cache = NCWidgetCache<String>()
        cache.remember([slot("w1", small)])
        cache.store("clock", for: "w1", size: small.size)
        #expect(cache.picture(for: "w1", size: small.size) == "clock")
        #expect(cache.picturesAll)
    }

    @Test func resizedWidget_hasNoPicture() {
        var cache = NCWidgetCache<String>()
        cache.store("clock", for: "w1", size: small.size)
        #expect(cache.picture(for: "w1", size: medium.size) == nil)
    }

    /// Widgets move down when notifications arrive; only their size decides whether a picture fits.
    @Test func movedWidget_keepsPicture() {
        var cache = NCWidgetCache<String>()
        cache.store("clock", for: "w1", size: small.size)
        #expect(cache.picture(for: "w1", size: small.offsetBy(dx: 0, dy: 120).size) == "clock")
    }

    @Test func subPointSizeNoise_stillMatches() {
        var cache = NCWidgetCache<String>()
        cache.store("clock", for: "w1", size: small.size)
        #expect(cache.picture(for: "w1", size: CGSize(width: 158.3, height: 157.8)) == "clock")
    }

    @Test func goneWidget_isForgotten() {
        var cache = NCWidgetCache<String>()
        cache.remember([slot("w1", small), slot("w2", medium)])
        cache.store("clock", for: "w1", size: small.size)
        cache.store("weather", for: "w2", size: medium.size)
        cache.remember([slot("w2", medium)])
        #expect(cache.picture(for: "w1", size: small.size) == nil)
        #expect(cache.picture(for: "w2", size: medium.size) == "weather")
        #expect(cache.pictureCount == 1)
        #expect(cache.layout.map(\.id) == ["w2"])
    }

    @Test func clear_dropsEverything() {
        var cache = NCWidgetCache<String>()
        cache.remember([slot("w1", small)])
        cache.store("clock", for: "w1", size: small.size)
        cache.clear()
        #expect(cache.isEmpty)
        #expect(cache.picture(for: "w1", size: small.size) == nil)
    }

    @Test func layoutWithAnUnpicturedWidget_isNotAllPictured() {
        var cache = NCWidgetCache<String>()
        cache.remember([slot("w1", small), slot("w2", medium)])
        cache.store("clock", for: "w1", size: small.size)
        #expect(!cache.picturesAll)
    }

    @Test func emptyCache_isNotAllPictured() {
        #expect(!NCWidgetCache<String>().picturesAll)
    }
}

@Suite("NC widget tree walks")
struct NCWidgetWalkPolicyTests {
    @Test func neverWalked_walks() {
        #expect(NCWidgetWalkPolicy.needsFullWalk(known: ["w1"], lastFullWalk: nil, now: 100))
    }

    @Test func recentWalk_readsQuickly() {
        #expect(!NCWidgetWalkPolicy.needsFullWalk(known: ["w1"], lastFullWalk: 95, now: 100))
    }

    @Test func oldWalk_walksAgain() {
        #expect(NCWidgetWalkPolicy.needsFullWalk(known: ["w1"], lastFullWalk: 90, now: 100))
    }

    @Test func noneKnown_walksEveryHalfSecond() {
        #expect(!NCWidgetWalkPolicy.needsFullWalk(known: [], lastFullWalk: 99.8, now: 100))
        #expect(NCWidgetWalkPolicy.needsFullWalk(known: [], lastFullWalk: 99.5, now: 100))
    }

    @Test func sameWidgets_quickReadHolds() {
        #expect(NCWidgetWalkPolicy.quickReadHolds(known: ["w1", "w2"], found: ["w1", "w2"]))
    }

    /// A menu lifts a second copy of a widget with the same identifier.
    @Test func liftedDuplicate_stillHolds() {
        #expect(NCWidgetWalkPolicy.quickReadHolds(known: ["w1", "w2"], found: ["w1", "w2", "w1"]))
    }

    @Test func addedRemovedOrReordered_walks() {
        #expect(!NCWidgetWalkPolicy.quickReadHolds(known: ["w1"], found: ["w1", "w2"]))
        #expect(!NCWidgetWalkPolicy.quickReadHolds(known: ["w1", "w2"], found: ["w1"]))
        #expect(!NCWidgetWalkPolicy.quickReadHolds(known: ["w1", "w2"], found: ["w2", "w1"]))
    }

    /// A stale parent from an earlier opening has no children.
    @Test func nothingFound_walks() {
        #expect(!NCWidgetWalkPolicy.quickReadHolds(known: ["w1"], found: []))
        #expect(!NCWidgetWalkPolicy.quickReadHolds(known: [], found: []))
    }

    @Test func firstEverOpening_readsWidgetsBeforeShowing() {
        #expect(NCWidgetWalkPolicy.readsWidgetsWhileOpening(hasLayout: false))
        #expect(!NCWidgetWalkPolicy.readsWidgetsWhileOpening(hasLayout: true))
    }

    @Test func rememberedLayout_listReadsSkipWidgetsWhileOpening() {
        #expect(!NCWidgetWalkPolicy.listReadIncludesWidgets(hasLayout: true, sinceOpening: 0.1))
        #expect(NCWidgetWalkPolicy.listReadIncludesWidgets(hasLayout: true, sinceOpening: 0.6))
        #expect(NCWidgetWalkPolicy.listReadIncludesWidgets(hasLayout: false, sinceOpening: 0.1))
    }
}

@Suite("NC widget capture timing and swaps")
struct NCWidgetCapturePolicyTests {
    private let a = CGRect(x: 16, y: 400, width: 158, height: 158)
    private let b = CGRect(x: 186, y: 400, width: 158, height: 158)

    @Test func allPictured_waitsForTheOpeningToSettle() {
        #expect(NCWidgetCapturePolicy.firstCaptureDelay(allPictured: true) == NCWidgetCapturePolicy.afterOpening)
        #expect(NCWidgetCapturePolicy.firstCaptureDelay(allPictured: false) == 0)
    }

    /// A slow read from the last opening must not drop the first capture of this one.
    @Test func captureFromAnEarlierOpening_doesntBlockTheNewOne() {
        #expect(NCWidgetCapturePolicy.mayStartCapture(running: nil, session: 3))
        #expect(NCWidgetCapturePolicy.mayStartCapture(running: 2, session: 3))
        #expect(!NCWidgetCapturePolicy.mayStartCapture(running: 3, session: 3))
    }

    @Test func heldCapture_waitsOutTheHold() {
        let wait = NCWidgetCapturePolicy.delay(now: 10, heldUntil: 10.4)
        #expect(abs(wait - 0.4) < 1e-9)
        #expect(NCWidgetCapturePolicy.delay(now: 10, heldUntil: 9) == 0)
    }

    @Test func retries_areBounded() {
        #expect(NCWidgetCapturePolicy.retryDelay(attempt: 0) == 0.15)
        #expect(NCWidgetCapturePolicy.retryDelay(attempt: NCWidgetCapturePolicy.retryDelays.count) == nil)
    }

    @Test func settledPictures_areAccepted() {
        let verdict = NCWidgetCapturePolicy.judge(captured: ["a": a, "b": b], pictured: ["a", "b"],
                                                  framesNow: ["a": a, "b": b])
        #expect(verdict == .init(accepted: ["a", "b"], retry: false))
    }

    /// The blank one keeps the picture it shows and is tried again; the good one is swapped in.
    @Test func blankPicture_isNotSwappedIn() {
        let verdict = NCWidgetCapturePolicy.judge(captured: ["a": a, "b": b], pictured: ["a"],
                                                  framesNow: ["a": a, "b": b])
        #expect(verdict == .init(accepted: ["a"], retry: true))
    }

    @Test func movedWidget_isNotSwappedIn() {
        let verdict = NCWidgetCapturePolicy.judge(captured: ["a": a, "b": b], pictured: ["a", "b"],
                                                  framesNow: ["a": a, "b": b.offsetBy(dx: 0, dy: 80)])
        #expect(verdict == .init(accepted: ["a"], retry: true))
    }

    @Test func resizedWidget_isNotSwappedIn() {
        let wide = CGRect(x: b.minX, y: b.minY, width: 344, height: 158)
        let verdict = NCWidgetCapturePolicy.judge(captured: ["b": b], pictured: ["b"], framesNow: ["b": wide])
        #expect(verdict == .init(accepted: [], retry: true))
    }

    @Test func widgetAddedDuringCapture_isRetried() {
        let verdict = NCWidgetCapturePolicy.judge(captured: ["a": a], pictured: ["a"], framesNow: ["a": a, "b": b])
        #expect(verdict == .init(accepted: ["a"], retry: true))
    }

    @Test func widgetGoneDuringCapture_isDropped() {
        let verdict = NCWidgetCapturePolicy.judge(captured: ["a": a, "b": b], pictured: ["a", "b"], framesNow: ["a": a])
        #expect(verdict == .init(accepted: ["a"], retry: false))
    }

    @Test func rememberedPictureOfAnotherSize_givesWayToAPlaceholder() {
        #expect(!NCWidgetCapturePolicy.keepsShownPicture(pictureSize: a.size, newSize: CGSize(width: 344, height: 158),
                                                         restored: true))
        #expect(NCWidgetCapturePolicy.keepsShownPicture(pictureSize: a.size, newSize: a.size, restored: true))
    }

    @Test func liveResize_keepsTheOldPictureUntilTheNewOne() {
        #expect(NCWidgetCapturePolicy.keepsShownPicture(pictureSize: a.size, newSize: CGSize(width: 344, height: 158),
                                                        restored: false))
    }
}
