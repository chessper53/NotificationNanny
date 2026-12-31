import AppKit
import Testing
@testable import NotificationNannyCore

private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "NotificationNannyTests_\(UUID().uuidString)")!
}

@Suite("Update schedule")
struct UpdateScheduleTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    @Test func neverChecked_isDue() {
        #expect(UpdateSchedule.isDue(lastCheck: nil, now: start))
    }

    @Test func dueAfterSevenDays() {
        #expect(!UpdateSchedule.isDue(lastCheck: start, now: start.addingTimeInterval(6 * day)))
        #expect(!UpdateSchedule.isDue(lastCheck: start, now: start.addingTimeInterval(7 * day - 1)))
        #expect(UpdateSchedule.isDue(lastCheck: start, now: start.addingTimeInterval(7 * day)))
        #expect(UpdateSchedule.isDue(lastCheck: start, now: start.addingTimeInterval(30 * day)))
    }

    @Test func clockSetBackBeforeTheLastCheck_isDue() {
        #expect(UpdateSchedule.isDue(lastCheck: start, now: start.addingTimeInterval(-day)))
    }

    @Test func nextCheckIsAWeekAfterTheLast() {
        #expect(UpdateSchedule.nextCheck(lastCheck: start, now: start.addingTimeInterval(day))
                == start.addingTimeInterval(7 * day))
        let late = start.addingTimeInterval(9 * day)
        #expect(UpdateSchedule.nextCheck(lastCheck: start, now: late) == late)
    }

    @Test func newerVersionComparison() {
        #expect(AppVersion.isNewer("8.0.7", than: "8.0.6"))
        #expect(AppVersion.isNewer("8.0.10", than: "8.0.9"))
        #expect(AppVersion.isNewer("9.0", than: "8.9.9"))
        #expect(!AppVersion.isNewer("8.0.6", than: "8.0.6"))
        #expect(!AppVersion.isNewer("8.1", than: "8.1.0"))
        #expect(!AppVersion.isNewer("8.0.5", than: "8.0.6"))
    }

    @Test func dotShowsOnlyForANewerKnownVersion() {
        #expect(UpdateSchedule.newerVersion(known: "8.0.7", running: "8.0.6") == "8.0.7")
        #expect(UpdateSchedule.newerVersion(known: "8.0.7", running: "8.0.7") == nil)
        #expect(UpdateSchedule.newerVersion(known: "8.0.6", running: "8.0.7") == nil)
        #expect(UpdateSchedule.newerVersion(known: nil, running: "8.0.6") == nil)
        #expect(UpdateSchedule.newerVersion(known: "8.0.7", running: nil) == nil)
    }
}

@Suite("Update availability") @MainActor
struct UpdateAvailabilityTests {
    private final class Fetcher {
        var latest: String?
        var calls = 0
        init(_ latest: String?) { self.latest = latest }
        func fetch() async -> String? { calls += 1; return latest }
    }

    @Test func storedNewerVersionShowsTheDotAtLaunch() {
        let store = UpdateStore(defaults: freshDefaults())
        store.newestKnown = "8.0.7"
        #expect(UpdateAvailability(store: store, running: "8.0.6", fetchLatest: { nil }).newerVersion == "8.0.7")
        // After updating, the same stored version is current and the dot is gone.
        #expect(UpdateAvailability(store: store, running: "8.0.7", fetchLatest: { nil }).newerVersion == nil)
    }

    @Test func checkStoresTheDateAndTheNewestVersion() async {
        let store = UpdateStore(defaults: freshDefaults())
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fetcher = Fetcher("8.0.7")
        let updates = UpdateAvailability(store: store, running: "8.0.6", now: { now }, fetchLatest: fetcher.fetch)
        #expect(updates.newerVersion == nil)
        await updates.checkNow()
        #expect(fetcher.calls == 1)
        #expect(updates.newerVersion == "8.0.7")
        #expect(store.lastCheck == now)
        #expect(store.newestKnown == "8.0.7")
    }

    @Test func checkIfDue_skipsARecentCheck() async {
        let store = UpdateStore(defaults: freshDefaults())
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        store.lastCheck = now.addingTimeInterval(-24 * 60 * 60)
        let fetcher = Fetcher("8.0.7")
        let updates = UpdateAvailability(store: store, running: "8.0.6", now: { now }, fetchLatest: fetcher.fetch)
        await updates.checkIfDue()
        #expect(fetcher.calls == 0)
        now = now.addingTimeInterval(7 * 24 * 60 * 60)
        await updates.checkIfDue()
        #expect(fetcher.calls == 1)
        #expect(updates.newerVersion == "8.0.7")
    }

    @Test func failedRequestKeepsTheKnownVersion() async {
        let store = UpdateStore(defaults: freshDefaults())
        store.newestKnown = "8.0.7"
        let updates = UpdateAvailability(store: store, running: "8.0.6", fetchLatest: { nil })
        await updates.checkNow()
        #expect(updates.newerVersion == "8.0.7")
        #expect(store.lastCheck != nil)
    }

    @Test func releaseNoLongerNewer_hidesTheDot() async {
        let store = UpdateStore(defaults: freshDefaults())
        store.newestKnown = "8.0.7"
        let updates = UpdateAvailability(store: store, running: "8.0.6", fetchLatest: { "8.0.6" })
        await updates.checkNow()
        #expect(updates.newerVersion == nil)
    }

    @Test func inertInstanceNeverFetches() async {
        let fetcher = Fetcher("9.0.0")
        let updates = UpdateAvailability(store: nil, running: "8.0.6", fetchLatest: fetcher.fetch)
        await updates.checkNow()
        await updates.checkIfDue()
        updates.startSchedule()
        #expect(fetcher.calls == 0)
        #expect(updates.newerVersion == nil)
    }
}

@Suite("Update dot")
struct UpdateDotTests {
    @Test func dotSitsAtTheBellsTopRight() {
        let size = NSSize(width: 20, height: 20)
        let c = UpdateDot.center(in: size)
        #expect(c.x > size.width / 2 && c.y < size.height / 2)
        // The whole dot stays inside the glyph.
        #expect(c.x + UpdateDot.diameter / 2 <= size.width && c.y - UpdateDot.diameter / 2 >= 0)
        let offset = UpdateDot.offsetFromButtonCenter(glyphSize: size)
        #expect(offset.dx == c.x - 10 && offset.dy == c.y - 10)
    }

    @Test func cutOutKeepsTheGlyphATemplate() throws {
        let glyph = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            NSColor.black.setFill()
            rect.fill()
            return true
        }
        glyph.isTemplate = true
        let image = UpdateDot.cutOut(glyph)
        #expect(image.isTemplate)
        #expect(image.size == glyph.size)

        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 20, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: 20, height: 20))
        NSGraphicsContext.restoreGraphicsState()
        // Bitmap rows count from the top, like the dot's centre.
        let c = UpdateDot.center(in: glyph.size)
        #expect(rep.colorAt(x: Int(c.x), y: Int(c.y))?.alphaComponent ?? 1 < 0.01)
        #expect(rep.colorAt(x: 3, y: 16)?.alphaComponent ?? 0 > 0.99)
    }

    @Test func menuDotIsAmberAndNotATemplate() {
        #expect(!UpdateDot.menuImage().isTemplate)
    }
}
