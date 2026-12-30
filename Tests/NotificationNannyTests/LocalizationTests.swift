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

    /// Literals that stay English on purpose: the small and large A glyphs of the size slider.
    private static let untranslatedLiterals: Set<String> = ["A"]

    /// MenuBarContent is not shown anywhere; the menu bar uses the settings window instead.
    private static let skippedFiles: Set<String> = ["MenuBarContent.swift"]

    /// Calls and argument labels whose first string literal is looked up as a key.
    private static let keyedLiteral: NSRegularExpression = {
        let calls = ["Text", "Button", "Toggle", "Label", "TextField", "Picker", "Section",
                     "LocalizedText", "LocalizedMarkdownText", "SettingsCardHeader", "SettingsNote",
                     "SettingsToggleRow", "toggleRow", "section", "sidebarItem"]
        let labels = ["title", "help", "note", "detail", "label", "zeroLabel", "defaultHelp", "newTitle"]
        let callees = calls.map { #"\b"# + $0 } + [#"\.help"#, #"\bloc\.string"#]
            + labels.map { #"\b"# + $0 + "Key:" }
        let prefix = "(?:" + callees.joined(separator: "|") + ")"
        return try! NSRegularExpression(pattern: prefix + #"\s*\(?\s*"((?:[^"\\]|\\.)*)""#)
    }()

    @Test func uiLiteralsAreEnglishKeys() throws {
        let english = Set(try Self.strings("en").keys)
        let ui = Self.resources.deletingLastPathComponent()
            .appendingPathComponent("Sources/NotificationNannyCore/UI")
        let files = try #require(FileManager.default.enumerator(at: ui, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && !Self.skippedFiles.contains($0.lastPathComponent) }
        #expect(files.count > 10)

        var checked = 0
        var missing: [String] = []
        for file in files {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                for match in Self.keyedLiteral.matches(in: line, range: range) {
                    let literal = String(line[Range(match.range(at: 1), in: line)!])
                        .replacingOccurrences(of: #"\""#, with: "\"")
                    // Interpolated literals resolve to format keys this scan cannot rebuild.
                    if literal.isEmpty || literal.contains(#"\("#) { continue }
                    checked += 1
                    if !english.contains(literal) && !Self.untranslatedLiterals.contains(literal) {
                        missing.append("\(file.lastPathComponent):\(index + 1) \(literal)")
                    }
                }
            }
        }
        #expect(checked > 100)
        #expect(missing == [])
    }

    @Test func tableLabelsAreEnglishKeys() throws {
        let english = Set(try Self.strings("en").keys)
        let labels = (SettingsColors.presets + SettingsColors.textPresets).map(\.0)
            + BannerAnimation.allCases.map(\.labelKey)
            + NotificationPosition.allCases.map(\.label)
        #expect(labels.filter { !english.contains($0) } == [])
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
