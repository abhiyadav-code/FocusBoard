import XCTest
@testable import FocusBoardKit

final class SchedulePolicyTests: XCTestCase {

    private let day = CalendarDate(year: 2026, month: 12, day: 30)
    private let work = CalendarChoice(id: "w", title: "Calendar", account: "Work (Exchange)", colorHex: "#111111", isWork: true)
    private let family = CalendarChoice(id: "f", title: "Family", account: "Google", colorHex: "#34C759", isWork: false)

    private func event(_ title: String, _ calendar: CalendarChoice, start: Int = 600, end: Int = 660,
                       wholeDay: Bool = false, free: Bool = false, declined: Bool = false) -> CalendarEvent {
        CalendarEvent(id: "\(calendar.id)-\(title)", title: title,
                      range: ClockRange(start: ClockTime(minutes: start), end: ClockTime(minutes: end)),
                      coversWholeDay: wholeDay, isFree: free, isDeclined: declined, calendar: calendar)
    }

    private func titles(_ events: [CalendarEvent]) -> [String] {
        SchedulePolicy.entries(from: events, on: day).map(\.title)
    }

    func testWorkHidesAllDayFreeAndDeclined() {
        XCTAssertEqual(titles([event("Meeting", work), event("Sam on leave", work, wholeDay: true),
                               event("Happy hour", work, free: true), event("No", work, declined: true),
                               event("Declined: OOTO", work)]), ["Meeting"])
    }

    func testPersonalKeepsAllDayAndFree() {
        let entries = SchedulePolicy.entries(from: [event("Birthday", family, wholeDay: true),
                                                    event("Pickup", family, start: 900, end: 930, free: true)], on: day)
        XCTAssertEqual(entries.map(\.title), ["Birthday", "Pickup"])
        XCTAssertEqual(entries.map(\.isAllDay), [true, false])
        XCTAssertEqual(entries.map(\.colorHex), ["#34C759", "#34C759"])
    }

    func testSameInviteOnTwoCalendarsKeepsTheWorkCopy() {
        let entries = SchedulePolicy.entries(from: [event("Dinner", family), event("Dinner", work)], on: day)
        XCTAssertEqual(entries.count, 1)
        XCTAssertNil(entries[0].colorHex)
    }

    func testOnlyWorkIsShownUntilAChoiceIsSaved() {
        XCTAssertEqual(CalendarChoice.applying(saved: nil, to: [work, family]).filter(\.isShown).map(\.id), ["w"])
        XCTAssertEqual(CalendarChoice.applying(saved: ["f"], to: [work, family]).filter(\.isShown).map(\.id), ["f"])
        XCTAssertTrue(CalendarChoice.applying(saved: [], to: [work, family]).filter(\.isShown).isEmpty)
    }

    func testSettingsListWorkFirst() {
        XCTAssertEqual(CalendarChoice.grouped([family, work]).map(\.account), ["Work (Exchange)", "Google"])
    }

    func testAllDayEventsStayOffTheTimeline() {
        let schedule = SchedulePolicy.entries(from: [event("Birthday", family, wholeDay: true), event("Meeting", work)], on: day)
        let p = FocusPresentation(board: Board(schedule: schedule), today: day, clock: ClockTime(hour: 12))
        XCTAssertEqual(p.todaySchedule.map(\.title), ["Meeting"])
        XCTAssertEqual(p.allDayToday.map(\.title), ["Birthday"])
    }

    func testNewFieldsSurviveARoundTrip() throws {
        let entry = SchedulePolicy.entries(from: [event("Birthday", family, wholeDay: true)], on: day)[0]
        XCTAssertEqual(try JSONDecoder().decode(ScheduleEntry.self, from: JSONEncoder().encode(entry)), entry)
    }
}
