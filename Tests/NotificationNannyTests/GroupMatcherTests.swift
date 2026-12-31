import Foundation
import Testing
@testable import NotificationNannyCore

@Suite("Group matcher")
struct GroupMatcherTests {
    private struct G: NotificationMatchingGroup {
        let id = UUID()
        var appNames: [String] = []
        var keywords: [String]? = nil
    }

    private func text(_ title: String = "", subtitle: String = "", body: String = "") -> NotificationText {
        NotificationText(title: title, subtitle: subtitle, body: body)
    }

    // MARK: One keyword

    @Test func ignoresCase_accents_andWidth() {
        #expect(GroupMatcher.contains("URGENT: deploy", keyword: "urgent"))
        #expect(GroupMatcher.contains("Rendez-vous au café", keyword: "CAFE"))
        #expect(GroupMatcher.contains("Ärger im Büro", keyword: "arger"))
        #expect(GroupMatcher.contains("ＡＢＣ meeting", keyword: "abc"))
        #expect(!GroupMatcher.contains("Lunch", keyword: "dinner"))
    }

    @Test func matchesInsideWords_andTrimsTheKeyword() {
        #expect(GroupMatcher.contains("Invoices are ready", keyword: "invoice"))
        #expect(GroupMatcher.contains("Build failed", keyword: "  failed \n"))
    }

    @Test func emptyKeyword_matchesNothing() {
        #expect(!GroupMatcher.contains("Anything", keyword: ""))
        #expect(!GroupMatcher.contains("Anything", keyword: "   "))
    }

    // MARK: A keyword list

    @Test func anyKeyword_inTitleSubtitleOrBody() {
        let words = ["urgent", "asap"]
        #expect(GroupMatcher.matches(words, text("Urgent")))
        #expect(GroupMatcher.matches(words, text("Hi", subtitle: "Reply ASAP")))
        #expect(GroupMatcher.matches(words, text("Hi", body: "can you look asap?")))
        #expect(!GroupMatcher.matches(words, text("Hi", subtitle: "later", body: "no rush")))
    }

    @Test func noActiveKeywords_matchesEverything() {
        #expect(GroupMatcher.matches(nil, text("Hi")))
        #expect(GroupMatcher.matches([], text("Hi")))
        #expect(GroupMatcher.matches(["", "  "], text("Hi")))
        #expect(GroupMatcher.activeKeywords([" a ", "", "b"]) == ["a", "b"])
    }

    // MARK: Choosing a group

    @Test func appOnlyGroups_matchAsBefore() {
        let slack = G(appNames: ["Slack"])
        let mail = G(appNames: ["Mail"])
        let groups = [slack, mail]
        #expect(GroupMatcher.group(in: groups, app: "Mail", text: text("Hi"))?.id == mail.id)
        #expect(GroupMatcher.group(in: groups, app: "Notes", text: text("Hi")) == nil)
        #expect(GroupMatcher.group(in: groups, app: nil, text: text("Hi")) == nil)
    }

    @Test func groupWithNoAppsAndNoKeywords_matchesNothing() {
        let empty = G()
        #expect(GroupMatcher.group(in: [empty], app: "Slack", text: text("urgent")) == nil)
        #expect(GroupMatcher.group(in: [G(keywords: ["", " "])], app: "Slack", text: text("urgent")) == nil)
    }

    @Test func keywordGroups_comeFirst_evenWhenListedLater() {
        let slack = G(appNames: ["Slack"])
        let urgent = G(appNames: ["Slack"], keywords: ["urgent"])
        let groups = [slack, urgent]
        #expect(GroupMatcher.group(in: groups, app: "Slack", text: text("URGENT: prod is down"))?.id == urgent.id)
        #expect(GroupMatcher.group(in: groups, app: "Slack", text: text("lunch?"))?.id == slack.id)
    }

    @Test func keywordGroups_inListOrder() {
        let first = G(keywords: ["deploy"])
        let second = G(keywords: ["deploy", "build"])
        let groups = [first, second]
        #expect(GroupMatcher.group(in: groups, app: "CI", text: text("deploy done"))?.id == first.id)
        #expect(GroupMatcher.group(in: groups, app: "CI", text: text("build done"))?.id == second.id)
    }

    @Test func appsAndKeywords_mustBothMatch() {
        let g = G(appNames: ["Slack"], keywords: ["urgent"])
        #expect(GroupMatcher.group(in: [g], app: "Slack", text: text("urgent")) != nil)
        #expect(GroupMatcher.group(in: [g], app: "Mail", text: text("urgent")) == nil)
        #expect(GroupMatcher.group(in: [g], app: "Slack", text: text("hello")) == nil)
    }

    @Test func keywordsWithoutApps_matchEveryApp() {
        let g = G(keywords: ["invoice"])
        #expect(GroupMatcher.group(in: [g], app: "Mail", text: text("Invoice 42"))?.id == g.id)
        #expect(GroupMatcher.group(in: [g], app: nil, text: text("Invoice 42"))?.id == g.id)
    }

    @Test func unreadableText_leavesOnlyAppOnlyGroups() {
        let slack = G(appNames: ["Slack"])
        let urgent = G(appNames: ["Slack"], keywords: ["urgent"])
        #expect(GroupMatcher.group(in: [urgent, slack], app: "Slack", text: nil)?.id == slack.id)
        #expect(GroupMatcher.group(in: [urgent], app: "Slack", text: nil) == nil)
    }

    @Test func text_isReadOnlyWhenAKeywordGroupCouldMatch() {
        var reads = 0
        let read = { () -> NotificationText? in reads += 1; return NotificationText(title: "urgent") }
        _ = GroupMatcher.group(in: [G(appNames: ["Slack"])], app: "Slack", text: read)
        _ = GroupMatcher.group(in: [G(appNames: ["Mail"], keywords: ["urgent"])], app: "Slack", text: read)
        #expect(reads == 0)
        _ = GroupMatcher.group(in: [G(appNames: ["Slack"], keywords: ["urgent"])], app: "Slack", text: read)
        #expect(reads == 1)
    }

    // MARK: Membership

    @Test func appOnlyTarget_releasesOnlyOtherAppOnlyGroups() {
        let a = G(appNames: ["Slack"])
        let b = G(appNames: [])
        let keyed = G(appNames: ["Slack"], keywords: ["urgent"])
        #expect(GroupMatcher.groupsReleasing("Slack", joining: b, from: [a, b, keyed]) == [a.id])
    }

    @Test func keywordTarget_releasesNothing() {
        let a = G(appNames: ["Slack"])
        let keyed = G(keywords: ["urgent"])
        #expect(GroupMatcher.groupsReleasing("Slack", joining: keyed, from: [a, keyed]).isEmpty)
    }

    // MARK: Typing keywords

    @Test func field_splitsAtCommas_trims_andDropsDuplicates() {
        #expect(GroupMatcher.keywords(fromField: " urgent, ASAP ,, asap、Café;cafe ") == ["urgent", "ASAP", "Café"])
        #expect(GroupMatcher.keywords(fromField: " , ") == nil)
        #expect(GroupMatcher.keywords(fromField: "") == nil)
    }

    @Test func adding_keepsExistingWords_andSkipsRepeats() {
        #expect(GroupMatcher.adding("build, Deploy", to: ["deploy"]) == ["deploy", "build"])
        #expect(GroupMatcher.adding("first", to: nil) == ["first"])
        #expect(GroupMatcher.adding("  ", to: nil) == nil)
    }

    // MARK: Reading text

    @Test func description_dropsTheAppName() {
        #expect(NotificationText.fromDescription("Slack, Jane Doe, are you there?", appName: "Slack")
                == NotificationText(body: "Jane Doe, are you there?"))
        #expect(NotificationText.fromDescription("\u{200E}Mail, Invoice", appName: "Mail")?.body == "Invoice")
        #expect(NotificationText.fromDescription("Reminder", appName: "Calendar")?.body == "Reminder")
        #expect(NotificationText.fromDescription("  ", appName: nil) == nil)
    }

    // MARK: Hiding during a test

    /// A hidden Slack banner shares the host with the test banner; only the test may show.
    @Test func runningTest_exemptsOnlyItsOwnBanner() {
        var tests = ActiveTests()
        #expect(tests.test(matching: "NotificationNanny, Test #12345, Thanks") == nil)
        tests.add(title: "Test #12345", group: nil)
        #expect(tests.test(matching: "NotificationNanny, Test #12345, Thanks")?.title == "Test #12345")
        #expect(tests.test(matching: "Slack, Jane Doe, deploy done") == nil)
        #expect(tests.test(matching: nil) == nil)
    }

    /// Tests clicked in a row are each tracked with the group they were sent for.
    @Test func severalTests_eachKeepTheirGroup() {
        var tests = ActiveTests()
        let work = UUID()
        tests.add(title: "Test #00001", group: nil)
        tests.add(title: "Test #00002", group: work)
        #expect(tests.test(matching: "NotificationNanny, Test #00001, Thanks")?.group == nil)
        #expect(tests.test(matching: "NotificationNanny, Test #00002, Thanks")?.group == work)
        tests.remove(title: "Test #00001")
        #expect(tests.test(matching: "NotificationNanny, Test #00001, Thanks") == nil)
        #expect(tests.test(titled: "Test #00002") != nil)
    }

    @Test @MainActor func testTitles_areUniqueAndFixedWidth() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = TestNotification.nextTitle(now: now)
        let second = TestNotification.nextTitle(now: now)
        #expect(first != second)
        #expect(first.count == "Test #00000".count && second.count == first.count)
    }

    /// A title read before its body arrives is read again, so a keyword in the body still hides it.
    @Test func titleWithoutBody_isReadAgainAtFirst() {
        let titleOnly = NotificationText(title: "Build finished")
        #expect(!NotificationRepositioner.textSettled(titleOnly, age: 0.2))
        #expect(NotificationRepositioner.textSettled(titleOnly, age: NotificationRepositioner.textSettleTime))
        #expect(NotificationRepositioner.textSettled(NotificationText(title: "Build", body: "secret"), age: 0))
    }
}
