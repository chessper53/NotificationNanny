import CoreGraphics
import Foundation
import Testing
@testable import NotificationNannyCore

/// Calendar's day view, read from the elements an expanded banner shows (positions measured on
/// macOS 27.0).
@Suite("Calendar day view")
struct CalendarDayViewTests {

    private typealias Element = CalendarDayView.Element

    private func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                      header: Bool = false) -> Element {
        Element(isImage: false, text: s, frame: CGRect(x: x, y: y, width: w, height: h), hasActions: header)
    }

    private var header: [Element] {
        [text("TIME SENSITIVE", 1414, 61, 89, 14, header: true),
         text("Team sync", 1414, 76, 128, 16, header: true),
         text("Today at 11:02\nmeet.google.com", 1414, 93, 106, 32, header: true)]
    }

    private func clock(_ hour: Int, _ minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
    }

    @Test func recordedBanner_givesAllDayRowNowLineAndEvents() throws {
        let elements = header + [
            text("Team sync", 1440, 207, 123, 18),
            text("Lunch", 1574, 215, 123, 17),
            text("11:00", 1388, 199, 38, 16),
            text("all-day", 1386, 141, 36, 17),
            Element(isImage: true, text: "Holiday", frame: CGRect(x: 1434, y: 143, width: 18, height: 12), hasActions: false),
            text("Boxing Day", 1453, 140, 243, 18),
        ]
        let day = try #require(CalendarDayView.read(elements, bannerMinX: 1350, firstButtonTop: 256, now: clock(11, 2)))
        // From 3.5 points above the whole day text to 5 above the first button.
        let top: CGFloat = 140 - 3.5
        let bottom: CGFloat = 256 - 5
        #expect(day.height == bottom - top)
        #expect(day.allDayLabel?.text == "all-day")
        #expect(day.allDay.map(\.text) == ["Boxing Day"])
        #expect(day.allDayIcon != nil)
        #expect(day.now?.text == "11:00")
        #expect(day.hours.isEmpty)
        #expect(day.events.map(\.text) == ["Team sync", "Lunch"])
        // Placed relative to the view: the event sits 70.5 points down, 90 in.
        let eventTop: CGFloat = 207 - top
        #expect(day.events.first?.frame.origin == CGPoint(x: 90, y: eventTop))
    }

    @Test func otherTimesInTheColumn_markHours() throws {
        let elements = header + [
            text("11:38", 1388, 199, 38, 16),
            text("12:00", 1388, 230, 38, 16),
            text("Team sync", 1440, 205, 123, 18),
        ]
        let day = try #require(CalendarDayView.read(elements, bannerMinX: 1350, firstButtonTop: 256, now: clock(11, 40)))
        #expect(day.now?.text == "11:38")
        #expect(day.hours.map(\.text) == ["12:00"])
        #expect(day.events.map(\.text) == ["Team sync"])
    }

    @Test func withoutAllDayEvents_theTimelineStartsAtTheTop() throws {
        let elements = header + [
            text("11:00", 1388, 150, 38, 16),
            text("Team sync", 1440, 158, 123, 18),
        ]
        let day = try #require(CalendarDayView.read(elements, bannerMinX: 1350, firstButtonTop: 256, now: clock(11, 0)))
        #expect(day.allDayHeight == 0)
        #expect(day.allDayLabel == nil)
        #expect(day.now?.text == "11:00")
        #expect(day.events.map(\.text) == ["Team sync"])
    }

    @Test func anotherAppsView_isLeftAlone() {
        let elements = header + [text("Shipped today", 1414, 140, 200, 18)]
        #expect(CalendarDayView.read(elements, bannerMinX: 1350, firstButtonTop: 256) == nil)
    }

    @Test func bannerWithoutAView_givesNone() {
        #expect(CalendarDayView.read(header, bannerMinX: 1350, firstButtonTop: 143) == nil)
    }

    @Test func times_inEveryClockStyle() {
        #expect(CalendarDayView.minutesOfDay("9:39") == 9 * 60 + 39)
        #expect(CalendarDayView.minutesOfDay("11.00") == 11 * 60)
        #expect(CalendarDayView.minutesOfDay("11:00 PM") == 23 * 60)
        #expect(CalendarDayView.minutesOfDay("12:30 AM") == 30)
        #expect(CalendarDayView.minutesOfDay("Team sync") == nil)
        #expect(CalendarDayView.minutesOfDay("25:00") == nil)
    }
}
