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
        for scale in [CGFloat(1), 1.25, 1.6] {
        for width in stride(from: CGFloat(30), through: 400, by: 6) {
            for height in stride(from: CGFloat(30), through: 300, by: 3) {
                let cell = DayCellLayout(width: width, height: height, scale: scale)
                XCTAssertGreaterThanOrEqual(cell.lineCapacity, 0)
                let used = cell.tasksTop + CGFloat(cell.lineCapacity) * cell.lineHeight
                    + CGFloat(max(cell.lineCapacity - 1, 0)) * cell.taskGap
                if cell.lineCapacity > 0 { XCTAssertLessThanOrEqual(used, height) }
                for count in 0...12 {
                    let split = cell.split(count: count)
                    XCTAssertEqual(split.titles + split.hidden, count)
                    XCTAssertLessThanOrEqual(split.titles + (split.hidden > 0 ? 1 : 0),
                                             max(cell.lineCapacity, 1))
                    if split.hidden == 0, count > 0 {
                        let text = CGFloat(cell.linesPerTitle(count: count) * count) * cell.lineHeight
                        let gaps = CGFloat(count - 1) * cell.taskGap
                        XCTAssertLessThanOrEqual(cell.tasksTop + text + gaps, height)
                    }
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

    func testTextGrowsWithTheWindowAndNeverShrinks() {
        XCTAssertEqual(WindowLayout(width: 520, height: 480).scale, 1)
        XCTAssertEqual(WindowLayout(width: 1120, height: 720).scale, 1)
        XCTAssertGreaterThan(WindowLayout(width: 2560, height: 1410).scale, 1.4)
        XCTAssertEqual(WindowLayout(width: 6000, height: 4000).scale, WindowLayout.maximumScale)
        // A wide but short window has no room for larger type.
        XCTAssertEqual(WindowLayout(width: 2560, height: 700).scale, 1)
    }

    func testBusyWeeksBorrowHeightAndTheGridStillFits() {
        for total in stride(from: CGFloat(200), through: 1400, by: 25) {
            for scale in [CGFloat(1), 1.3, 1.6] {
                for busiest in [[0, 0, 0, 0, 0], [2, 12, 2, 0, 0], [9, 9, 9, 9, 9], [0, 0, 0, 0, 40]] {
                    let heights = WeekHeights.heights(busiest: busiest, cellWidth: 200, available: total, scale: scale)
                    XCTAssertEqual(heights.reduce(0, +), total, accuracy: 0.01)
                    XCTAssertGreaterThanOrEqual(heights.min()!, total / 5 * 0.6 - 0.01)
                    XCTAssertEqual(heights.max()!, heights[busiest.firstIndex(of: busiest.max()!)!], accuracy: 0.01)
                }
            }
        }
        // Dots need no extra height, so narrow windows keep an even grid.
        XCTAssertEqual(Set(WeekHeights.heights(busiest: [0, 9, 0, 0, 0], cellWidth: 40, available: 250)), [50])
    }

    func testTickingOffATaskHidesItAndUndoBringsItBack() {
        let snapshot = GoogleTasksSnapshot(fetchedAt: Date(), lists: [
            GoogleTaskList(id: "L1", title: "One", tasks: [GoogleTask(id: "a", title: "A")]),
            GoogleTaskList(id: "L2", title: "Two", tasks: [GoogleTask(id: "b", title: "B", due: "2026-12-31")]),
        ])
        func open(_ s: GoogleTasksSnapshot) -> [String] {
            LiveBoard.compose(snapshot: s, plan: .empty, schedule: []).items.map(\.id).sorted()
        }
        XCTAssertEqual(snapshot.listId(ofTask: "b"), "L2")
        XCTAssertNil(snapshot.listId(ofTask: "zzz"))
        let done = snapshot.applying(.completed(true), toTask: "b")
        XCTAssertEqual(open(done), ["gt:a"])
        XCTAssertEqual(done.applying(.completed(false), toTask: "b").lists[1].tasks[0].due, "2026-12-31")
        XCTAssertEqual(open(done.applying(.completed(false), toTask: "b")), ["gt:a", "gt:b"])
    }

    func testMovingATaskChangesOnlyItsDate() {
        let snapshot = GoogleTasksSnapshot(fetchedAt: Date(), lists: [
            GoogleTaskList(id: "L", title: "One", tasks: [GoogleTask(id: "a", title: "A", due: "2026-12-31", notes: "n")])])
        let day = CalendarDate(year: 2027, month: 1, day: 4)
        let moved = snapshot.applying(.due(day), toTask: "a")
        let item = LiveBoard.compose(snapshot: moved, plan: .empty, schedule: []).items[0]
        XCTAssertEqual(item.due, day)
        XCTAssertEqual(item.note, "n")
        XCTAssertNil(moved.applying(.due(nil), toTask: "a").task("a")?.due)

        func body(_ change: TaskChange) -> String { String(decoding: change.body, as: UTF8.self) }
        XCTAssertEqual(body(.due(day)), #"{"due":"2027-01-04T00:00:00.000Z"}"#)
        XCTAssertEqual(body(.due(nil)), #"{"due":null}"#)
        XCTAssertEqual(body(.completed(true)), #"{"status":"completed"}"#)
        XCTAssertEqual(body(.completed(false)), #"{"completed":null,"status":"needsAction"}"#)
    }

    func testNoteLinksAreWebAddressesOnly() {
        let note = "Draft: https://example.com/doc/1 and again https://example.com/doc/1, file:///etc/passwd, "
            + "me@example.com, http://example.org."
        let item = Item(id: "gt:a", title: "A", workstreamId: "w", due: nil, note: note)
        XCTAssertEqual(item.noteLinks.map(\.absoluteString), ["https://example.com/doc/1", "http://example.org"])
        XCTAssertEqual(Item.webLinks(in: "On example.com/apply: due Friday").map(\.url.absoluteString), ["http://example.com/apply"])
        XCTAssertEqual(item.googleTaskId, "a")
        XCTAssertNil(Item(id: "plan-1", title: "P", workstreamId: "w", due: nil).googleTaskId)
    }

    func testScheduleOfAnotherDay() {
        let monday = CalendarDate(year: 2027, month: 1, day: 4)
        let p = FocusPresentation(board: BoardStore.sample(), today: CalendarDate(year: 2026, month: 12, day: 30),
                                  clock: ClockTime(hour: 12))
        XCTAssertFalse(p.schedule(on: monday).isEmpty)
        XCTAssertTrue(p.schedule(on: monday).allSatisfy { $0.date == monday })
        XCTAssertEqual(p.schedule(on: p.today), p.todaySchedule)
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
