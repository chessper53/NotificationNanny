import Foundation

/// The words of a notification that keywords are matched against.
package struct NotificationText: Equatable {
    package var title: String
    package var subtitle: String
    package var body: String

    package init(title: String = "", subtitle: String = "", body: String = "") {
        self.title = title
        self.subtitle = subtitle
        self.body = body
    }

    package var isEmpty: Bool { title.isEmpty && subtitle.isEmpty && body.isEmpty }

    /// For banners without labelled lines: the description is "App, Title, Body", and all of it
    /// after the app is matched as one body.
    package static func fromDescription(_ description: String, appName: String?) -> NotificationText? {
        var text = cleanAXString(description).trimmingCharacters(in: .whitespacesAndNewlines)
        if let appName, !appName.isEmpty, text.hasPrefix(appName + ", ") {
            text.removeFirst(appName.count + 2)
        }
        return text.isEmpty ? nil : NotificationText(body: text)
    }
}

/// A group that takes notifications by their app, their text, or both.
package protocol NotificationMatchingGroup {
    var id: UUID { get }
    var appNames: [String] { get }
    /// nil or empty matches by app alone.
    var keywords: [String]? { get }
}

/// Which group a notification belongs to.
///
/// A group matches when its app list is empty or holds the app, and its keyword list is empty
/// or one keyword is in the title, subtitle or body. A group with neither matches nothing.
/// Groups with keywords are more specific, so they are tried first, in list order; then the
/// groups matched by app alone, as before keywords existed.
package enum GroupMatcher {
    /// The keywords that take part in matching: trimmed, without empty entries.
    package static func activeKeywords(_ keywords: [String]?) -> [String] {
        (keywords ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    package static func hasKeywords(_ group: some NotificationMatchingGroup) -> Bool {
        !activeKeywords(group.keywords).isEmpty
    }

    /// Ignores case, accents and character width, so "cafe" finds "Café" and "ＡＢ" finds "ab".
    package static func contains(_ text: String, keyword: String) -> Bool {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return false }
        return text.range(of: keyword, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
    }

    package static func matches(_ keywords: [String]?, _ text: NotificationText) -> Bool {
        let active = activeKeywords(keywords)
        guard !active.isEmpty else { return true }
        let fields = [text.title, text.subtitle, text.body]
        return active.contains { keyword in fields.contains { contains($0, keyword: keyword) } }
    }

    /// The group for a notification. `text` is read only when a keyword group could take this
    /// app, and nil text leaves only the groups matched by app alone.
    package static func group<G: NotificationMatchingGroup>(in groups: [G], app: String?,
                                                            text: () -> NotificationText?) -> G? {
        let candidates = groups.filter { hasKeywords($0) && ($0.appNames.isEmpty || app.map($0.appNames.contains) == true) }
        if !candidates.isEmpty, let text = text() {
            if let match = candidates.first(where: { matches($0.keywords, text) }) { return match }
        }
        guard let app else { return nil }
        return groups.first { !hasKeywords($0) && $0.appNames.contains(app) }
    }

    package static func group<G: NotificationMatchingGroup>(in groups: [G], app: String?,
                                                            text: NotificationText?) -> G? {
        group(in: groups, app: app, text: { text })
    }

    /// The groups an app leaves when it is added to `target`: an app sits in one group matched
    /// by app alone, but may also be in any number of keyword groups.
    package static func groupsReleasing<G: NotificationMatchingGroup>(_ app: String, joining target: G,
                                                                      from groups: [G]) -> [UUID] {
        guard !hasKeywords(target) else { return [] }
        return groups.filter { $0.id != target.id && !hasKeywords($0) && $0.appNames.contains(app) }.map(\.id)
    }

    /// The apps `group` gives up when its keywords become `keywords`: once it has none it is
    /// matched by app alone, and an app another such group already holds stays there.
    package static func appsReleased<G: NotificationMatchingGroup>(by group: G, settingKeywords keywords: [String]?,
                                                                   in groups: [G]) -> [String] {
        guard hasKeywords(group), activeKeywords(keywords).isEmpty else { return [] }
        let held = Set(groups.filter { $0.id != group.id && !hasKeywords($0) }.flatMap(\.appNames))
        return group.appNames.filter(held.contains)
    }

    /// Words typed into one field, split at commas; nil when none are left, as stored.
    package static func keywords(fromField field: String) -> [String]? {
        let separators = CharacterSet(charactersIn: ",，、;\n")
        var seen: Set<String> = []
        let words = field.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)).inserted }
        return words.isEmpty ? nil : words
    }

    /// Adds typed words to a list, skipping ones already there; nil when the result is empty.
    package static func adding(_ field: String, to keywords: [String]?) -> [String]? {
        Self.keywords(fromField: (activeKeywords(keywords) + [field]).joined(separator: ","))
    }
}
