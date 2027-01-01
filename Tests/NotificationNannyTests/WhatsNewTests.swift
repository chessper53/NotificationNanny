import Foundation
import Testing
@testable import NotificationNannyCore

@Suite("What's new") @MainActor
struct WhatsNewTests {
    private let notes = ["8.0.7": ["Line"], "8.0.9": ["Other"]]

    private func makeStore() -> (WhatsNewStore, UserDefaults) {
        let defaults = UserDefaults(suiteName: "NotificationNannyTests_\(UUID().uuidString)")!
        return (WhatsNewStore(defaults: defaults), defaults)
    }

    @Test func firstInstall_showsNoCard() {
        let (store, defaults) = makeStore()
        store.noteLaunch(version: "8.0.7")
        #expect(store.cardVersion(running: "8.0.7", notes: notes) == nil)
        #expect(defaults.string(forKey: WhatsNewStore.Key.lastSeenVersion) == "8.0.7")
    }

    @Test func newVersion_showsTheCardUntilClosed() {
        let (store, _) = makeStore()
        store.noteLaunch(version: "8.0.6")
        store.noteLaunch(version: "8.0.7")
        #expect(store.cardVersion(running: "8.0.7", notes: notes) == "8.0.7")
        // A relaunch on the same version still owes the card: only closing it clears it.
        store.noteLaunch(version: "8.0.7")
        #expect(store.cardVersion(running: "8.0.7", notes: notes) == "8.0.7")
        store.close()
        #expect(store.cardVersion(running: "8.0.7", notes: notes) == nil)
        store.noteLaunch(version: "8.0.7")
        #expect(store.cardVersion(running: "8.0.7", notes: notes) == nil)
    }

    @Test func closedCardReturnsForTheNextVersion() {
        let (store, _) = makeStore()
        store.noteLaunch(version: "8.0.6")
        store.noteLaunch(version: "8.0.7")
        store.close()
        store.noteLaunch(version: "8.0.9")
        #expect(store.cardVersion(running: "8.0.9", notes: notes) == "8.0.9")
    }

    @Test func missingNotesEntry_showsNothing() {
        let (store, _) = makeStore()
        store.noteLaunch(version: "8.0.6")
        store.noteLaunch(version: "8.0.8")
        #expect(store.cardVersion(running: "8.0.8", notes: notes) == nil)
    }

    @Test func downgrade_showsNothing() {
        let (store, _) = makeStore()
        store.noteLaunch(version: "8.0.9")
        store.noteLaunch(version: "8.0.7")
        #expect(store.cardVersion(running: "8.0.7", notes: notes) == nil)
    }

    @Test func showingTheCardSavesNothing() {
        let (store, defaults) = makeStore()
        store.noteLaunch(version: "8.0.6")
        store.noteLaunch(version: "8.0.7")
        let before = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("whatsNew") }
        let model = WhatsNewModel(store: store, running: "8.0.7", notes: notes)
        #expect(model.version == "8.0.7")
        #expect(model.lines == ["Line"])
        let after = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("whatsNew") }
        #expect(NSDictionary(dictionary: before).isEqual(to: after))
        model.close()
        #expect(model.version == nil)
        #expect(WhatsNewModel(store: store, running: "8.0.7", notes: notes).version == nil)
    }

    @Test func modelNotesTheLaunch() {
        let (store, _) = makeStore()
        store.noteLaunch(version: "8.0.6")
        let model = WhatsNewModel(store: store, running: "8.0.7", notes: notes)
        #expect(model.version == nil)
        model.noteLaunch()
        #expect(model.version == "8.0.7")
    }

    @Test func shippedNotesAreLocalizationKeys() throws {
        #expect(WhatsNew.notes["8.0.7"]?.count == 3)
        // 8.0.8 only fixes 8.0.7, so updates straight from 8.0.6 still see what changed.
        #expect(WhatsNew.notes["8.0.8"] == WhatsNew.notes["8.0.7"])
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/en.lproj/Localizable.strings")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let english = try #require(plist as? [String: String])
        for line in WhatsNew.notes.values.flatMap({ $0 }) {
            #expect(english[line] != nil, "\(line) is not a localization key")
        }
    }

    @Test func releaseNotesLinkPointsAtTheTag() {
        #expect(WhatsNew.releaseNotesURL(for: "8.0.7").absoluteString
                == "https://github.com/chessper53/NotificationNanny/releases/tag/v8.0.7")
    }
}
