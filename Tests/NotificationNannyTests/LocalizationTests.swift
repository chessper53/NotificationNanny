import Foundation
import Testing
@testable import NotificationNannyCore

@Suite("Localization")
struct LocalizationTests {
    private static let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources")

    private static var languages: [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: resources.path)) ?? []
        return names.filter { $0.hasSuffix(".lproj") }
            .map { String($0.dropLast(".lproj".count)) }
            .sorted()
    }

    private static func strings(_ language: String) throws -> [String: String] {
        let url = resources.appendingPathComponent("\(language).lproj/Localizable.strings")
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(plist as? [String: String])
    }

    /// Specifiers keyed by argument position, so a translation may reorder positional ones.
    private static func specifiers(_ text: String) -> [String] {
        let pattern = #"%(?:(\d+)\$)?[-+ #0']*\d*(?:\.\d+)?(?:hh|h|ll|l|q|L|z|t|j)?([@dDiuUxXoOfFeEgGcCsSpaA%])"#
        let regex = try! NSRegularExpression(pattern: pattern)
        var next = 1
        var found: [(Int, String)] = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let conversion = String(text[Range(match.range(at: 2), in: text)!])
            if conversion == "%" { continue }
            let position: Int
            if let range = Range(match.range(at: 1), in: text) {
                position = Int(text[range])!
            } else {
                position = next
                next += 1
            }
            found.append((position, conversion))
        }
        return found.sorted { $0.0 < $1.0 }.map { "\($0.0)$\($0.1)" }
    }

    @Test func everyLanguageHasEnglishKeys() throws {
        let english = Set(try Self.strings("en").keys)
        #expect(Self.languages.count > 1)
        for language in Self.languages where language != "en" {
            let keys = Set(try Self.strings(language).keys)
            #expect(english.subtracting(keys).sorted() == [], "\(language) misses keys")
            #expect(keys.subtracting(english).sorted() == [], "\(language) has extra keys")
        }
    }

    @Test func formatSpecifiersMatchEnglish() throws {
        let english = try Self.strings("en")
        for language in Self.languages where language != "en" {
            let translated = try Self.strings(language)
            for (key, value) in english {
                guard let other = translated[key] else { continue }
                #expect(Self.specifiers(other) == Self.specifiers(value), "\(language): \(key)")
            }
        }
    }

    @Test func specifierParsingHandlesPositions() {
        #expect(Self.specifiers("Resume (paused until %@)") == ["1$@"])
        #expect(Self.specifiers("%2$@ of %1$d, 100%%") == ["1$d", "2$@"])
    }

    @Test func pickerLanguagesMatchBundles() throws {
        let picker = AppLanguage.allCases.filter { $0 != .system }.map(\.rawValue).sorted()
        #expect(picker == Self.languages)

        let info = Self.resources.appendingPathComponent("Info.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil)
        let declared = try #require((plist as? [String: Any])?["CFBundleLocalizations"] as? [String])
        #expect(declared.sorted() == Self.languages)
    }
}
