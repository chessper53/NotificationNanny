import Testing
@testable import NotificationNannyCore

@Suite("Notification Center menu filter")
struct NCMenuFilterTests {

    private func action(_ title: String) -> NCMenuItem { NCMenuItem(kind: .action, title: title, occurrence: 0) }
    private let separator = NCMenuItem(kind: .separator, title: "", occurrence: 0)

    @Test func leadingAppActions_goWithTheirSeparator() {
        let items = [action("Reply"), action("Mark as Read"), separator, action("Options")]
        #expect(NCMenuFilter.withoutAppActions(items, appActions: ["Reply", "Mark as Read"]) == [action("Options")])
    }

    @Test func onlyLeadingActions_areDropped() {
        let items = [action("Reply"), separator, action("Options"), action("Reply")]
        #expect(NCMenuFilter.withoutAppActions(items, appActions: ["Reply"]) == [action("Options"), action("Reply")])
    }

    @Test func menuWithoutAppActions_losesOnlyALeadingSeparator() {
        let items = [separator, action("Options")]
        #expect(NCMenuFilter.withoutAppActions(items, appActions: []) == [action("Options")])
    }

    @Test func otherFirstItem_keepsEverything() {
        let items = [action("Options"), separator, action("Reply")]
        #expect(NCMenuFilter.withoutAppActions(items, appActions: ["Reply"]) == items)
    }

    @Test func headersStopTheDrop() {
        let header = NCMenuItem(kind: .header, title: "Reply", occurrence: 0)
        #expect(NCMenuFilter.withoutAppActions([header, separator], appActions: ["Reply"]) == [header, separator])
    }
}
