import CoreGraphics
import Foundation

/// Calendar's expanded banner shows the day around the event: a row of whole day events, a red
/// line at the current time and the events near it. Calendar draws it and only its texts and
/// their places reach Accessibility, so ours redraws the layout from those; the calendars'
/// colours don't.
struct CalendarDayView: Equatable {
    struct Item: Equatable {
        let text: String
        /// In points from the view's top left, at scale 1.
        let frame: CGRect
    }

    /// From the top of the whole day row to the bottom of the view, at scale 1.
    let height: CGFloat
    let allDayHeight: CGFloat
    /// The row's label, such as Calendar's "all day", what it lists, and the icon of an entry
    /// that has one.
    let allDayLabel: Item?
    let allDay: [Item]
    let allDayIcon: CGRect?
    /// The current time and where its line runs, and the hours marked along the left.
    let now: Item?
    let hours: [Item]
    let events: [Item]

    /// An element of the expanded banner, as read from Accessibility.
    struct Element {
        let isImage: Bool
        let text: String
        /// Screen frame.
        let frame: CGRect
        /// The header's texts open the banner's menu; the day view's offer no actions.
        let hasActions: Bool
    }

    /// Native gaps, measured on macOS 27.0: the view starts 3.5 points above its first text and
    /// ends 5 points above the first button.
    static let topInset: CGFloat = 3.5
    static let bottomGap: CGFloat = 5

    /// Reads the view from the banner's elements; nil when the banner doesn't show one.
    static func read(_ elements: [Element], bannerMinX: CGFloat, firstButtonTop: CGFloat,
                     now clock: Date = Date()) -> CalendarDayView? {
        let parts = elements.filter { !$0.hasActions && $0.frame.maxY <= firstButtonTop }
        guard let topText = parts.map(\.frame.minY).min() else { return nil }
        let top = topText - topInset
        func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -bannerMinX, dy: -top) }

        // A first line with a label, an entry and no time is the whole day row; without whole
        // day events Calendar leaves it out and the timeline starts at the top.
        let topLine = parts.filter { $0.frame.midY < topText + 12 }
        let isAllDayRow = topLine.filter { !$0.isImage }.count > 1 && !topLine.contains { isTime($0.text) }
        let firstRow = isAllDayRow ? topLine : []
        let texts = firstRow.filter { !$0.isImage }.sorted { $0.frame.minX < $1.frame.minX }
        let allDayHeight = (firstRow.map(\.frame.maxY).max() ?? topText) + topInset - top
        let rest = parts.filter { p in !firstRow.contains { $0.frame == p.frame } && !p.isImage }
        // Times in the left column: the one nearest the clock is now, the rest mark hours.
        let left = rest.map(\.frame.minX).min() ?? 0
        let times = rest.filter { isTime($0.text) && $0.frame.minX < left + 20 }
        let minutes = Calendar.current.dateComponents([.hour, .minute], from: clock)
        let current = (minutes.hour ?? 0) * 60 + (minutes.minute ?? 0)
        let now = times.min { abs((minutesOfDay($0.text) ?? 0) - current) < abs((minutesOfDay($1.text) ?? 0) - current) }
        let hours = times.filter { $0.frame != now?.frame }
        let events = rest.filter { p in !times.contains { $0.frame == p.frame } }.sorted { $0.frame.minY < $1.frame.minY }
        // Only Calendar's layout: another app's view is left to that app.
        guard now != nil || texts.count > 1 else { return nil }

        return CalendarDayView(
            height: firstButtonTop - bottomGap - top,
            allDayHeight: texts.isEmpty ? 0 : allDayHeight,
            allDayLabel: texts.count > 1 ? texts.first.map { Item(text: $0.text, frame: local($0.frame)) } : nil,
            allDay: texts.dropFirst(texts.count > 1 ? 1 : 0).map { Item(text: $0.text, frame: local($0.frame)) },
            allDayIcon: firstRow.first { $0.isImage }.map { local($0.frame) },
            now: now.map { Item(text: $0.text, frame: local($0.frame)) },
            hours: hours.map { Item(text: $0.text, frame: local($0.frame)) },
            events: events.map { Item(text: $0.text, frame: local($0.frame)) })
    }

    /// "11:00", "9:39", "11.00" or "11:00 AM": a time on the timeline.
    static func isTime(_ text: String) -> Bool {
        minutesOfDay(text) != nil
    }

    private static let timePattern = try! NSRegularExpression(
        pattern: #"^(\d{1,2})[:.](\d{2})\s?(?:([AaPp])\.?[Mm]\.?)?$"#)

    static func minutesOfDay(_ text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard let m = timePattern.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        func group(_ i: Int) -> String? { Range(m.range(at: i), in: t).map { String(t[$0]) } }
        guard var hour = group(1).flatMap(Int.init), let minute = group(2).flatMap(Int.init),
              hour < 24, minute < 60 else { return nil }
        if let half = group(3) {
            hour %= 12
            if half.lowercased() == "p" { hour += 12 }
        }
        return hour * 60 + minute
    }
}
