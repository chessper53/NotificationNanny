import SwiftUI
import AppKit


/// Group chips with an optional leading scope and a named add action.
struct GroupScopeBar: View {
    struct Item: Identifiable {
        let id: UUID
        let name: String
        /// Marks a group that matches by keywords, and one that hides its banners.
        var matchesKeywords = false
        var hidesBanners = false
    }

    /// nil for the leading chip, or for none while there are no groups.
    @Binding var selection: UUID?
    /// The leading chip, as "All apps"; nil for none.
    var allTitleKey: String? = nil
    let groups: [Item]
    let newTitleKey: String
    let deleteHelpKey: String
    /// Shown under the row until there is a group.
    let emptyNoteKey: String
    let onCreate: (String) -> UUID
    let onDelete: (UUID) -> Void

    @ObservedObject private var loc = LocalizationManager.shared
    @State private var adding = false
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            bar
            if groups.isEmpty && !adding {
                SettingsNote(emptyNoteKey)
                    .padding(.leading, 2)
            }
        }
    }

    private var bar: some View {
        HStack(alignment: .center, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let allTitleKey {
                        chip(title: loc.string(allTitleKey), selected: selection == nil) { selection = nil }
                    }
                    ForEach(groups) { group in
                        chip(title: group.name, selected: selection == group.id,
                             badges: badges(of: group),
                             onDelete: { onDelete(group.id) }) { selection = group.id }
                    }
                }
                .padding(.vertical, 1)
            }

            if adding {
                HStack(spacing: 6) {
                    TextField(loc.string("Name"), text: $newName)
                        .textFieldStyle(.roundedBorder).controlSize(.small).font(.caption)
                        .frame(width: 120)
                        .onSubmit(commit)
                    Button(loc.string("Create"), action: commit)
                        .buttonStyle(.nannyProminent).controlSize(.mini)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button { newName = ""; adding = false } label: {
                        Image(systemName: "xmark").font(.caption2)
                    }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                }
            } else {
                // Name the action so users know the plus creates a group.
                Button { adding = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.nannyAccent)
                        LocalizedText(newTitleKey).font(.caption)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Color.nannyRaised(0.08), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
        }
    }

    private func commit() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        selection = onCreate(name)
        newName = ""
        adding = false
    }

    private func badges(of group: Item) -> [(symbol: String, helpKey: String)] {
        (group.matchesKeywords ? [("text.magnifyingglass", "Matches notifications by keywords")] : [])
            + (group.hidesBanners ? [("eye.slash", "Hides its banners")] : [])
    }

    private func chip(title: String, selected: Bool, badges: [(symbol: String, helpKey: String)] = [],
                      onDelete: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button(action: { withAnimation(.easeInOut(duration: 0.15), action) }) {
                HStack(spacing: 4) {
                    Text(title).font(.caption).lineLimit(1)
                    ForEach(badges, id: \.symbol) { badge in
                        Image(systemName: badge.symbol)
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.nannyAccent)
                            .help(loc.string(badge.helpKey))
                    }
                }
                .padding(.leading, 10).padding(.trailing, onDelete == nil ? 10 : 5).padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            if let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
                        .padding(.trailing, 8).padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .foregroundStyle(selected ? Color.white.opacity(0.7) : Color.secondary)
                .help(loc.string(deleteHelpKey))
            }
        }
        .background(selected ? Color.nannyProminent : Color.clear)
        .foregroundStyle(selected ? Color.white : Color.primary)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(selected ? Color.clear : Color.nannyRaised(0.15), lineWidth: 1))
    }
}

/// Move apps into or out of the selected group.
struct GroupAppPicker: View {
    /// Read membership from the group so imported apps remain editable before they send a
    /// notification.
    let assigned: [String]
    let knownApps: [String]
    /// The other group an app outside this one is in now, if any.
    let owner: (String) -> String?
    let noteKey: String
    let onAdd: (String) -> Void
    let onRemove: (String) -> Void

    @ObservedObject private var loc = LocalizationManager.shared
    @State private var appFilter = ""
    private let iconCache = AppIconCache.shared

    /// Use the unique app name as identity across assigned and available sections.
    private struct AppPick: Identifiable, Equatable {
        let name: String
        let isAssigned: Bool
        var id: String { name }
    }

    var body: some View {
        let assigned = assigned.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let query = appFilter.trimmingCharacters(in: .whitespaces)
        let available = knownApps
            .filter { !assigned.contains($0) }
            .filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        // Use one ForEach so row identity survives membership changes. Keep the separator inside
        // the first available row.
        let rows = assigned.map { AppPick(name: $0, isAssigned: true) }
                 + available.map { AppPick(name: $0, isAssigned: false) }

        SettingsCard {
            HStack(spacing: 6) {
                LocalizedText("Assigned Apps").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text("\(assigned.count)")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.nannyWash(0.22), in: Capsule())
                Spacer()
                if knownApps.count > 8 { filterField }
            }

            ScrollView(showsIndicators: true) {
                // Use eager layout to keep assigned rows visible at the top when the picker opens.
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(rows) { row in
                        if row.name == available.first && !assigned.isEmpty {
                            Divider().padding(.vertical, 3).padding(.horizontal, 6)
                        }
                        appRow(row.name, isAssigned: row.isAssigned)
                    }

                    if rows.isEmpty {
                        LocalizedText(knownApps.isEmpty
                            ? "No apps seen yet. Receive a notification from any app and it will appear here."
                            : "No apps match your filter.")
                            .font(.caption2).foregroundStyle(Color.nannyNote)
                            .padding(.horizontal, 6).padding(.vertical, 6)
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(minHeight: 60, maxHeight: 160)
            .background(Color.nannyInset(0.15), in: RoundedRectangle(cornerRadius: 6))

            SettingsNote(noteKey)
        }
    }

    private var filterField: some View {
        HStack(spacing: 3) {
            Image(systemName: "magnifyingglass")
                .font(.caption2).foregroundStyle(.tertiary)
            TextField(loc.string("Filter"), text: $appFilter)
                .textFieldStyle(.plain).font(.caption)
                .frame(width: 110)
            if !appFilter.isEmpty {
                Button { appFilter = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.caption2)
                }
                .buttonStyle(.plain).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(Color.nannyRaised(0.06), in: Capsule())
    }

    private func appRow(_ appName: String, isAssigned: Bool) -> some View {
        // Membership is exclusive; show which existing group the app will leave.
        let currentOwner = isAssigned ? nil : owner(appName)

        return Button {
            if isAssigned { onRemove(appName) } else { onAdd(appName) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isAssigned ? "checkmark.circle.fill" : "circle")
                    .font(.caption)
                    .foregroundStyle(isAssigned ? Color.nannyAccent : Color.secondary.opacity(0.5))
                if let icon = iconCache.icon(for: appName) {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                } else {
                    // Reserve icon space without a placeholder that could look like a second
                    // selection control.
                    Color.clear.frame(width: 16, height: 16)
                }
                Text(appName).font(.caption).lineLimit(1)
                Spacer(minLength: 4)
                if let currentOwner {
                    Text(String(format: loc.string("in “%@”"), currentOwner))
                        .font(.caption2).foregroundStyle(Color.nannyNote).lineLimit(1)
                        .help(loc.string("Assigning this app here will move it out of this group."))
                }
            }
            .padding(.vertical, 3).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isAssigned ? Color.nannyWash(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
    }
}

/// The words a group matches, as removable chips, and a field to add more.
struct GroupKeywordsCard: View {
    let keywords: [String]?
    /// Whether the group has apps; without any its words match every app.
    let hasApps: Bool
    /// nil once the last word is removed, so the group matches by app alone as before.
    let onChange: ([String]?) -> Void

    @ObservedObject private var loc = LocalizationManager.shared
    @State private var draft = ""

    var body: some View {
        let words = GroupMatcher.activeKeywords(keywords)
        SettingsCard {
            SettingsCardHeader("Keywords")
            if !words.isEmpty {
                ChipFlowLayout(spacing: 6) {
                    ForEach(words, id: \.self) { word in chip(word, in: words) }
                }
            }
            HStack(spacing: 6) {
                TextField(loc.string("Add words, separated by commas"), text: $draft)
                    .textFieldStyle(.roundedBorder).controlSize(.small).font(.caption)
                    .onSubmit(commit)
                Button(loc.string("Add"), action: commit)
                    .buttonStyle(.nannyProminent).controlSize(.mini)
                    .disabled(GroupMatcher.keywords(fromField: draft) == nil)
            }
            SettingsNote("Matches notifications whose title or text contains any of these words. Leave empty to match every notification from the apps above.")
            if !words.isEmpty && !hasApps {
                SettingsNote("No apps picked, so these words match notifications from every app.")
            }
        }
    }

    private func commit() {
        guard GroupMatcher.keywords(fromField: draft) != nil else { return }
        onChange(GroupMatcher.adding(draft, to: keywords))
        draft = ""
    }

    private func chip(_ word: String, in words: [String]) -> some View {
        HStack(spacing: 4) {
            Text(word).font(.caption).lineLimit(1)
            Button {
                let rest = words.filter { $0 != word }
                onChange(rest.isEmpty ? nil : rest)
            } label: {
                Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(loc.string("Remove keyword"))
        }
        .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 4)
        .background(Color.nannyRaised(0.08), in: Capsule())
    }
}

/// Lays chips out in rows, wrapping to the card's width.
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !row.indices.isEmpty && row.width + spacing + size.width > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
