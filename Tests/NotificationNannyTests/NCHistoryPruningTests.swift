import Testing
@testable import NotificationNannyCore

@Suite("Notification Center history pruning")
struct NCHistoryPruningTests {

    private func rows(_ app: String, _ count: Int, prefix: String = "") -> [NCListEntry] {
        (0..<count).map {
            .row(NCPanelRow(id: "\(prefix)\(app)\($0)", appName: app, title: "", subtitle: "", body: "", isStack: false))
        }
    }

    @Test func atTheLimit_closesNothing() {
        let snap = NCPanelSnapshot.build(from: rows("Mail", 25))
        #expect(NCHistoryPruning.rowsToClose(in: snap).isEmpty)
    }

    @Test func pastTheLimit_closesTheRowsAfterTheFirst25() {
        let snap = NCPanelSnapshot.build(from: rows("Mail", 27))
        #expect(NCHistoryPruning.rowsToClose(in: snap).map(\.id) == ["Mail25", "Mail26"])
    }

    @Test func eachAppHasItsOwnLimit() {
        let snap = NCPanelSnapshot.build(from: rows("Mail", 3) + rows("Messages", 4))
        let closed = NCHistoryPruning.rowsToClose(in: snap, keep: 2).map(\.id)
        #expect(Set(closed) == ["Mail2", "Messages2", "Messages3"])
    }

    @Test func rowsAcrossSections_countTogether() {
        let history: [NCListEntry] = [.heading("Notification Center"), .button] + rows("Mail", 2, prefix: "old")
        let snap = NCPanelSnapshot.build(from: rows("Mail", 2) + history)
        #expect(NCHistoryPruning.rowsToClose(in: snap, keep: 3).map(\.id) == ["oldMail1"])
    }
}
