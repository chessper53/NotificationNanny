import Foundation
import Testing
@testable import NotificationNannyCore

@Suite("Recent display event")
struct RecentDisplayEventTests {

    private let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test func noEvents_isNil() {
        #expect(RecentDisplayEvent.describe(now: now, events: [("wake", nil), ("screen change", nil)]) == nil)
    }

    @Test func olderThanFiveSeconds_isNil() {
        let events: [(String, Date?)] = [("wake", now.addingTimeInterval(-5.5))]
        #expect(RecentDisplayEvent.describe(now: now, events: events) == nil)
    }

    @Test func exactlyFiveSeconds_counts() {
        let events: [(String, Date?)] = [("wake", now.addingTimeInterval(-5))]
        #expect(RecentDisplayEvent.describe(now: now, events: events) == "5000ms since last wake")
    }

    @Test func theLatestEventWins() {
        let events: [(String, Date?)] = [("wake", now.addingTimeInterval(-3)),
                                         ("screen change", now.addingTimeInterval(-0.25))]
        #expect(RecentDisplayEvent.describe(now: now, events: events) == "250ms since last screen change")
    }

    @Test func missingEvents_areSkipped() {
        let events: [(String, Date?)] = [("wake", nil), ("screen change", now.addingTimeInterval(-1))]
        #expect(RecentDisplayEvent.describe(now: now, events: events) == "1000ms since last screen change")
    }
}
