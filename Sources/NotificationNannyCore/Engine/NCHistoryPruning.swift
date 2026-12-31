/// Optional history cleanup for the custom Notification Center.
enum NCHistoryPruning {
    /// Every app's rows past its first `keep` in list order, newest first in Notification Center.
    static func rowsToClose(in snapshot: NCPanelSnapshot, keep: Int = 25) -> [NCPanelRow] {
        let rowsByApp = Dictionary(grouping: snapshot.sections.flatMap { $0.groups }.flatMap(\.rows),
                                   by: \.appName)
        var result: [NCPanelRow] = []
        for rows in rowsByApp.values where rows.count > keep {
            result.append(contentsOf: rows.dropFirst(keep))
        }
        return result
    }
}
