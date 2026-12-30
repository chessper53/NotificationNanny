/// Native banner and row menus list the app's actions first, then a separator.
enum NCMenuFilter {
    /// The menu without those leading actions and their separator, for when ours shows them as
    /// buttons.
    static func withoutAppActions(_ items: [NCMenuItem], appActions: [String]) -> [NCMenuItem] {
        var items = items
        while let first = items.first, first.kind == .action, appActions.contains(first.title) { items.removeFirst() }
        if items.first?.kind == .separator { items.removeFirst() }
        return items
    }
}
