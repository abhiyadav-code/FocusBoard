import XCTest
@testable import FocusBoardKit

final class LiveBoardTests: XCTestCase {

    private let plan = BoardStore.sample()
    private let websiteParent = "c2FtcGxlNjgwMmU4ZWI1Yg"

    private func compose(_ tasks: [GoogleTask], title: String = "Projects") -> Board {
        LiveBoard.compose(
            snapshot: GoogleTasksSnapshot(fetchedAt: Date(), lists: [GoogleTaskList(id: "L", title: title, tasks: tasks)]),
            plan: plan, schedule: [])
    }

    func testSubtaskJoinsItsPlannedWorkstreamAndKeepsGoogleTitle() {
        let board = compose([
            GoogleTask(id: websiteParent, title: "🌐 Website relaunch — spring"),
            GoogleTask(id: "c2FtcGxlNjk4YmZiNmUyNw", title: "Renamed", parent: websiteParent,
                       due: "2026-12-31T00:00:00.000Z"),
        ])
        XCTAssertEqual(board.items.count, 1)
        XCTAssertEqual(board.items[0].title, "Renamed")
        XCTAssertEqual(board.items[0].workstreamId, "website")
        XCTAssertEqual(board.items[0].kind, .milestone)
        XCTAssertEqual(board.items[0].due, CalendarDate(year: 2026, month: 12, day: 31))
        XCTAssertEqual(board.workstreams.first { $0.id == "website" }?.label, "Website relaunch")
    }

    func testTasksGoneFromGoogleDoNotComeBackFromThePlan() {
        let board = compose([GoogleTask(id: "abc", title: "Only this")])
        XCTAssertEqual(board.items.map(\.id), ["gt:abc"])
    }

    func testCompletedTasksAreNotShown() {
        XCTAssertTrue(compose([GoogleTask(id: "abc", title: "Done", status: "completed")]).items.isEmpty)
    }

    func testUnknownGroupAndLooseTaskEachGetAWorkstream() {
        let board = compose([
            GoogleTask(id: "g", title: "Training"),
            GoogleTask(id: "c", title: "Course", parent: "g"),
            GoogleTask(id: "x", title: "Loose one"),
        ])
        XCTAssertEqual(board.items.first { $0.id == "gt:c" }?.workstreamId, "gt-group:g")
        XCTAssertEqual(board.items.first { $0.id == "gt:x" }?.workstreamId, "gt-list:L")
        XCTAssertEqual(board.workstreams.first { $0.id == "gt-list:L" }?.label, "Projects")
        XCTAssertTrue(board.validate().filter { $0.kind.hasPrefix("orphan") }.isEmpty)
    }

    /// A Google task id is the web app's id in base64.
    func testDerivedLinkDecodesTheTaskId() {
        var checked = 0
        for item in plan.items where item.id.hasPrefix("gt:") {
            let task = GoogleTask(id: String(item.id.dropFirst(3)), title: item.title)
            XCTAssertEqual(LiveBoard.link(for: task), item.url, item.title)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 30)
    }

    func testOnlyHTTPSLinksAreTrusted() {
        let task = GoogleTask(id: "%%%", title: "x", webViewLink: "file:///etc/passwd")
        XCTAssertEqual(LiveBoard.link(for: task), "https://tasks.google.com/")
    }
}

final class WindowLayoutTests: XCTestCase {

    /// Sweeps every window size a drag can pass through.
    func testEveryCellSizeFitsWhatItPromises() {
        for width in stride(from: CGFloat(30), through: 400, by: 3) {
            for height in stride(from: CGFloat(30), through: 300, by: 3) {
                let cell = DayCellLayout(width: width, height: height)
                XCTAssertGreaterThanOrEqual(cell.lineCapacity, 0)
                let used = cell.tasksTop + CGFloat(cell.lineCapacity) * DayCellLayout.lineHeight
                if cell.lineCapacity > 0 { XCTAssertLessThanOrEqual(used, height) }
                for count in 0...12 {
                    let split = cell.split(count: count)
                    XCTAssertEqual(split.titles + split.hidden, count)
                    XCTAssertLessThanOrEqual(split.titles + (split.hidden > 0 ? 1 : 0),
                                             max(cell.lineCapacity, 1))
                    if split.hidden == 0, count > 0 {
                        XCTAssertLessThanOrEqual(cell.linesPerTitle(count: count) * count,
                                                 cell.lineCapacity)
                    }
                }
            }
        }
    }

    func testGrowingTheWindowNeverShowsLess() {
        var last = 0
        for height in stride(from: CGFloat(30), through: 300, by: 1) {
            let lines = DayCellLayout(width: 120, height: height).lineCapacity
            // The band appearing may cost one line, once.
            XCTAssertGreaterThanOrEqual(lines, last - 1)
            last = max(last, lines)
        }
    }

    func testSidebarLeavesTheCalendarMostOfTheWindow() {
        for width in stride(from: WindowLayout.minimumWidth, through: 3000, by: 10) {
            let layout = WindowLayout(width: width, height: 600)
            XCTAssertFalse(layout.isStacked)
            XCTAssertLessThan(layout.sidebarWidth, width * 0.4)
        }
        XCTAssertTrue(WindowLayout(width: 520, height: 900).isStacked)
    }

    func testThemeRunsMergeAcrossTheWeek() {
        let board = BoardStore.sample()
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1
        let p = FocusPresentation(board: board, today: CalendarDate(year: 2026, month: 12, day: 30),
                                  clock: ClockTime(hour: 12), calendar: calendar)
        let runs = ThemeRun.runs(in: p.cells(inWeek: 1))
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs[0].startColumn, 1)
        XCTAssertEqual(runs[0].length, 5)
    }

    func testOverlappingMeetingsNeverShareSpace() {
        let day = CalendarDate(year: 2026, month: 12, day: 30)
        func entry(_ id: String, _ start: Int, _ end: Int) -> ScheduleEntry {
            ScheduleEntry(id: id, title: id, date: day,
                          range: ClockRange(start: ClockTime(minutes: start), end: ClockTime(minutes: end)),
                          kind: .meeting)
        }
        let placed = PlacedEntry.place([entry("a", 540, 660), entry("b", 570, 600),
                                        entry("c", 600, 630), entry("d", 700, 730)])
        XCTAssertEqual(placed.count, 4)
        for (i, x) in placed.enumerated() {
            for y in placed.dropFirst(i + 1) where x.entry.range.overlaps(y.entry.range) {
                XCTAssertNotEqual(x.column, y.column)
                XCTAssertEqual(x.columnCount, y.columnCount)
            }
        }
        XCTAssertEqual(placed.first { $0.id == "d" }?.columnCount, 1)
    }
}
