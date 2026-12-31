import Combine
import Foundation
import Testing
@testable import NotificationNannyCore

@Suite("Keyword groups in settings") @MainActor
struct KeywordGroupSettingsTests {
    private func makeSettings() -> (AppSettings, () -> AppSettings) {
        let name = "KeywordGroupSettingsTests_\(UUID().uuidString)"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).json")
        let make = { AppSettings(defaults: UserDefaults(suiteName: name)!, knownAppsFileURL: url) }
        return (make(), make)
    }

    private func edit(_ s: AppSettings, _ id: UUID, _ mutate: (inout AppGroup) -> Void) {
        let i = s.appGroups.firstIndex { $0.id == id }!
        mutate(&s.appGroups[i])
    }

    private func text(_ title: String, body: String = "") -> () -> NotificationText? {
        { NotificationText(title: title, body: body) }
    }

    // MARK: Saved before keywords

    @Test func appGroupSavedWithoutKeywords_decodesAsBefore() throws {
        let json = """
        {"id":"00000000-0000-0000-0000-000000000001","name":"Chat","appNames":["Slack"],
         "placement":{"position":"bottomLeft","xOffset":0,"yOffset":0},"bannerScale":1.2}
        """.data(using: .utf8)!
        let g = try JSONDecoder().decode(AppGroup.self, from: json)
        #expect(g.keywords == nil)
        #expect(g.hidesBanners == nil)
        #expect(!GroupMatcher.hasKeywords(g))
        // Encoding it again writes no new keys, so older versions read it unchanged.
        let back = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(g)) as? [String: Any])
        #expect(back["keywords"] == nil)
        #expect(back["hidesBanners"] == nil)
    }

    @Test func soundGroupSavedWithoutKeywords_decodesAsBefore() throws {
        let json = #"{"id":"00000000-0000-0000-0000-000000000002","name":"Chat","appNames":["Slack"],"sound":"Glass","volume":0.5}"#
        let g = try JSONDecoder().decode(SoundGroup.self, from: Data(json.utf8))
        #expect(g.keywords == nil)
        let back = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(g)) as? [String: Any])
        #expect(back["keywords"] == nil)
        #expect(Set(back.keys) == ["id", "name", "appNames", "sound", "volume"])
    }

    @Test func oldSettings_resolveExactlyAsBefore() throws {
        let (s, make) = makeSettings()
        let work = s.addGroup(name: "Work")
        s.addApp("Slack", toGroup: work)
        edit(s, work) { $0.bannerScale = 1.5 }
        s.flushPendingSaves()
        let fresh = make()
        #expect(fresh.groupID(forApp: "Slack", text: text("anything")) == work)
        #expect(fresh.groupID(forApp: "Mail", text: text("anything")) == nil)
        #expect(fresh.effectiveBannerScale(forGroupID: fresh.groupID(forApp: "Slack", text: { nil }))
                == fresh.effectiveBannerScale(for: "Slack"))
        #expect(!fresh.hidesAnyBanners)
    }

    // MARK: Which group

    @Test func keywordGroup_winsOverAppGroup_forMatchingText() {
        let (s, _) = makeSettings()
        let slack = s.addGroup(name: "Slack")
        s.addApp("Slack", toGroup: slack)
        let urgent = s.addGroup(name: "Urgent")
        edit(s, urgent) { $0.keywords = ["urgent"]; $0.bannerScale = 2 }
        s.addApp("Slack", toGroup: urgent)
        #expect(s.groupID(forApp: "Slack", text: text("Urgent: prod down")) == urgent)
        #expect(s.groupID(forApp: "Slack", text: text("lunch?")) == slack)
        #expect(s.groupID(forApp: "Slack", text: { nil }) == slack)
        #expect(s.effectiveBannerScale(forGroupID: s.groupID(forApp: "Slack", text: text("urgent"))) == 2)
        // Without text, the app name lookups still find the app's own group.
        #expect(s.group(for: "Slack")?.id == slack)
    }

    @Test func keywordGroupWithoutApps_takesAnyApp() {
        let (s, _) = makeSettings()
        let invoices = s.addGroup(name: "Invoices")
        edit(s, invoices) { $0.keywords = ["invoice"] }
        #expect(s.groupID(forApp: "Mail", text: text("Your invoice")) == invoices)
        #expect(s.groupID(forApp: "Mail", text: text("Hello")) == nil)
    }

    // MARK: Membership

    @Test func app_canBeInItsGroupAndInKeywordGroups() {
        let (s, _) = makeSettings()
        let slack = s.addGroup(name: "Slack")
        let urgent = s.addGroup(name: "Urgent")
        edit(s, urgent) { $0.keywords = ["urgent"] }
        s.addApp("Slack", toGroup: slack)
        s.addApp("Slack", toGroup: urgent)
        #expect(s.group(by: slack)?.appNames == ["Slack"])
        #expect(s.group(by: urgent)?.appNames == ["Slack"])
        // Adding it to another app only group still moves it, but leaves the keyword group.
        let other = s.addGroup(name: "Other")
        s.addApp("Slack", toGroup: other)
        #expect(s.group(by: slack)?.appNames == [])
        #expect(s.group(by: urgent)?.appNames == ["Slack"])
        #expect(s.group(by: other)?.appNames == ["Slack"])
    }

    @Test func addingTwice_keepsOneEntry() {
        let (s, _) = makeSettings()
        let g = s.addGroup(name: "G")
        s.addApp("Slack", toGroup: g)
        s.addApp("Slack", toGroup: g)
        #expect(s.group(by: g)?.appNames == ["Slack"])
    }

    @Test func clearingKeywords_resolvesByListOrder() {
        let (s, _) = makeSettings()
        let first = s.addGroup(name: "First")
        let second = s.addGroup(name: "Second")
        edit(s, second) { $0.keywords = ["urgent"] }
        s.addApp("Slack", toGroup: first)
        s.addApp("Slack", toGroup: second)
        edit(s, second) { $0.keywords = nil }
        #expect(s.groupID(forApp: "Slack", text: text("urgent")) == first)
    }

    @Test func soundMembership_followsTheSameRule() {
        let (s, _) = makeSettings()
        let plain = s.addSoundGroup(name: "Plain")
        let keyed = s.addSoundGroup(name: "Keyed")
        s.updateSoundGroup(keyed) { $0.keywords = ["urgent"] }
        s.addApp("Slack", toSoundGroup: plain)
        s.addApp("Slack", toSoundGroup: keyed)
        #expect(s.soundGroup(by: plain)?.appNames == ["Slack"])
        #expect(s.soundGroup(by: keyed)?.appNames == ["Slack"])
    }

    // MARK: Sounds

    @Test func keywordSoundGroup_playsForMatchingText() {
        let (s, _) = makeSettings()
        s.allAppsSound = "Ping"
        let plain = s.addSoundGroup(name: "Plain")
        s.addApp("Slack", toSoundGroup: plain)
        s.updateSoundGroup(plain) { $0.sound = .sound("Glass") }
        let urgent = s.addSoundGroup(name: "Urgent")
        s.updateSoundGroup(urgent) { $0.keywords = ["urgent"]; $0.sound = .sound("Sosumi"); $0.volume = 0.4 }
        #expect(s.notificationSound(forApp: "Slack", text: text("urgent"))?.sound == "Sosumi")
        #expect(s.notificationSound(forApp: "Slack", text: text("urgent"))?.volume == 0.4)
        #expect(s.notificationSound(forApp: "Mail", text: text("so urgent"))?.sound == "Sosumi")
        #expect(s.notificationSound(forApp: "Slack", text: text("hi"))?.sound == "Glass")
        #expect(s.notificationSound(forApp: "Mail", text: text("hi"))?.sound == "Ping")
        #expect(s.notificationSound(for: "Slack")?.sound == "Glass")
    }

    // MARK: Hiding

    @Test func hiding_followsTheMatchedGroup() {
        let (s, _) = makeSettings()
        let slack = s.addGroup(name: "Slack")
        s.addApp("Slack", toGroup: slack)
        let noise = s.addGroup(name: "Noise")
        edit(s, noise) { $0.keywords = ["build passed"]; $0.hidesBanners = true }
        #expect(s.hidesAnyBanners)
        #expect(s.hidesBanners(forGroupID: s.groupID(forApp: "Slack", text: text("Build passed on main"))))
        #expect(!s.hidesBanners(forGroupID: s.groupID(forApp: "Slack", text: text("Build failed"))))
        #expect(!s.hidesBanners(forGroupID: nil))
        edit(s, noise) { $0.hidesBanners = nil }
        #expect(!s.hidesAnyBanners)
    }

    @Test func hiding_needsKeywords_andComesBackWithThem() {
        let (s, _) = makeSettings()
        let slack = s.addGroup(name: "Slack")
        s.addApp("Slack", toGroup: slack)
        edit(s, slack) { $0.hidesBanners = true }
        #expect(!s.hidesAnyBanners)
        #expect(!s.hidesBanners(forGroupID: s.groupID(forApp: "Slack", text: text("Lunch?"))))
        edit(s, slack) { $0.keywords = ["urgent"] }
        #expect(s.hidesBanners(forGroupID: s.groupID(forApp: "Slack", text: text("Urgent: deploy"))))
        edit(s, slack) { $0.keywords = nil }
        #expect(!s.hidesAnyBanners)
        #expect(s.group(by: slack)?.hidesBanners == true)
    }

    // MARK: Backups

    @Test func export_roundTripsKeywordsAndHiding() throws {
        let (s, _) = makeSettings()
        let g = s.addGroup(name: "Urgent")
        s.addApp("Slack", toGroup: g)
        edit(s, g) { $0.keywords = ["urgent", "Café"]; $0.hidesBanners = true }
        let sound = s.addSoundGroup(name: "Loud")
        s.updateSoundGroup(sound) { $0.keywords = ["alarm"]; $0.sound = .sound("Glass") }
        let data = try s.exportData()
        let decoded = try JSONDecoder().decode(AppSettings.SettingsExport.self, from: data)
        #expect(decoded.schemaVersion == AppSettings.currentExportSchemaVersion)

        let (other, _) = makeSettings()
        try other.importData(data)
        #expect(other.appGroups == s.appGroups)
        #expect(other.group(by: g)?.keywords == ["urgent", "Café"])
        #expect(other.group(by: g)?.hidesBanners == true)
        #expect(other.soundGroup(by: sound)?.keywords == ["alarm"])
    }

    @Test func oldBackupGroups_importWithoutKeywords() throws {
        let backup = """
        {"schemaVersion": 3, "placements": {}, "targetDisplayID": 0, "autoDismissSeconds": 0, "bannerScale": 1.0,
         "pauseWhileStreaming": false, "presets": [],
         "appGroups": [{"id":"00000000-0000-0000-0000-000000000003","name":"Chat","appNames":["Slack"],
                        "targetDisplayID":0,"placement":{"position":"topLeft","xOffset":0,"yOffset":0}}],
         "soundGroups": [{"id":"00000000-0000-0000-0000-000000000004","name":"Ding","appNames":["Mail"],"volume":1}]}
        """.data(using: .utf8)!
        let (s, _) = makeSettings()
        try s.importData(backup)
        #expect(s.appGroups.first?.keywords == nil)
        #expect(s.appGroups.first?.hidesBanners == nil)
        #expect(s.soundGroups.first?.keywords == nil)
        #expect(s.groupID(forApp: "Slack", text: text("anything"))?.uuidString == "00000000-0000-0000-0000-000000000003")
    }

    @Test func keywords_persistAcrossInit() {
        let (s, make) = makeSettings()
        let g = s.addGroup(name: "Urgent")
        edit(s, g) { $0.keywords = ["urgent"]; $0.hidesBanners = true }
        s.flushPendingSaves()
        let fresh = make()
        #expect(fresh.group(by: g)?.keywords == ["urgent"])
        #expect(fresh.group(by: g)?.hidesBanners == true)
    }

    // MARK: Removing the last keyword

    /// Slack stays in Chat, the app only group that had it first; the former keyword group keeps
    /// only Mail.
    @Test func lastKeywordRemoved_leavesEachAppInOneAppOnlyGroup() {
        let (s, _) = makeSettings()
        let chat = s.addGroup(name: "Chat")
        s.addApp("Slack", toGroup: chat)
        let deploys = s.addGroup(name: "Deploys")
        s.setKeywords(["deploy"], forGroup: deploys)
        s.addApp("Slack", toGroup: deploys)
        s.addApp("Mail", toGroup: deploys)
        s.setKeywords(nil, forGroup: deploys)
        #expect(s.group(by: chat)?.appNames == ["Slack"])
        #expect(s.group(by: deploys)?.appNames == ["Mail"])
        #expect(s.group(by: deploys)?.keywords == nil)
        let owners = s.appGroups.filter { !GroupMatcher.hasKeywords($0) && $0.appNames.contains("Slack") }
        #expect(owners.map(\.id) == [chat])
    }

    @Test func removingOneOfSeveralKeywords_keepsTheApps() {
        let (s, _) = makeSettings()
        let chat = s.addGroup(name: "Chat")
        s.addApp("Slack", toGroup: chat)
        let deploys = s.addGroup(name: "Deploys")
        s.setKeywords(["deploy", "build"], forGroup: deploys)
        s.addApp("Slack", toGroup: deploys)
        s.setKeywords(["build"], forGroup: deploys)
        #expect(s.group(by: deploys)?.appNames == ["Slack"])
    }

    @Test func lastSoundKeywordRemoved_leavesEachAppInOneAppOnlyGroup() {
        let (s, _) = makeSettings()
        let chat = s.addSoundGroup(name: "Chat")
        s.addApp("Slack", toSoundGroup: chat)
        let deploys = s.addSoundGroup(name: "Deploys")
        s.setKeywords(["deploy"], forSoundGroup: deploys)
        s.addApp("Slack", toSoundGroup: deploys)
        s.addApp("Mail", toSoundGroup: deploys)
        s.setKeywords(nil, forSoundGroup: deploys)
        #expect(s.soundGroup(by: chat)?.appNames == ["Slack"])
        #expect(s.soundGroup(by: deploys)?.appNames == ["Mail"])
    }

    /// The editor writes only on an edit; setting the stored words again changes nothing.
    @Test func unchangedKeywords_dontWrite() {
        let (s, _) = makeSettings()
        let g = s.addGroup(name: "Deploys")
        s.setKeywords(["deploy"], forGroup: g)
        let sound = s.addSoundGroup(name: "Deploys")
        s.setKeywords(["deploy"], forSoundGroup: sound)
        var writes = 0
        let a = s.$appGroups.dropFirst().sink { _ in writes += 1 }
        let b = s.$soundGroups.dropFirst().sink { _ in writes += 1 }
        s.setKeywords(["deploy"], forGroup: g)
        s.setKeywords(["deploy"], forSoundGroup: sound)
        #expect(writes == 0)
        a.cancel()
        b.cancel()
    }
}
