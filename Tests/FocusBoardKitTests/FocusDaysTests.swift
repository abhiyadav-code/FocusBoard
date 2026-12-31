//
//  FocusDaysTests.swift
//  FocusBoardKitTests
//
//  The "Focus days" list: read, changed, written back, and read again.
//

import XCTest
@testable import FocusBoardKit

final class FocusDaysTests: XCTestCase {

    private let today = CalendarDate(year: 2026, month: 12, day: 30)      // a Wednesday
    private func jan(_ day: Int) -> CalendarDate { CalendarDate(year: 2027, month: 1, day: day) }

    private let settings = """
        Area: Site | #C2557A | project p-site
        Area: Admin | #7A8899 | project p-admin | removed
        Area: Hiring | #C08A2E
        Break: 2026-12-24 to 2027-01-01 | Holidays
        A line somebody added
        """

    private func task(_ id: String, _ title: String, _ day: CalendarDate?, _ notes: String? = nil,
                      status: String = "needsAction", updated: String? = nil) -> GoogleTask {
        GoogleTask(id: id, title: title, status: status, due: day.map(TaskChange.timestamp), notes: notes, updated: updated)
    }

    private func snapshot(_ focus: [GoogleTask]?) -> GoogleTasksSnapshot {
        var lists = [GoogleTaskList(id: "L1", title: "Work", tasks: [
            GoogleTask(id: "p-site", title: "🌐 Website — relaunch"),
            GoogleTask(id: "t1", title: "Write copy", parent: "p-site", due: TaskChange.timestamp(jan(4))),
            GoogleTask(id: "p-admin", title: "Admin"),
            GoogleTask(id: "t2", title: "Expenses", parent: "p-admin", due: TaskChange.timestamp(jan(5))),
        ])]
        if let focus { lists.append(GoogleTaskList(id: "F", title: "Focus Days", tasks: focus)) }
        return GoogleTasksSnapshot(fetchedAt: Date(), lists: lists)
    }

    private func shown(_ days: FocusDays, plan: Board = .empty) -> FocusPresentation {
        let board = LiveBoard.compose(snapshot: snapshot([]), plan: plan, schedule: [])
        return FocusPresentation(board: days.applied(to: board), today: today, clock: ClockTime(hour: 9))
    }

    private var sample: [GoogleTask] {
        [task("s", "FocusBoard settings", nil, settings),
         task("a", "Copy week", jan(4), "Area: Site\nPlanned by Robin: 2027-01-04 Copy week\nhttps://example.com/draft"),
         task("b", "Copy week", jan(5), "Area: Website\nPlanned by Robin: 2027-01-05 Copy week"),
         task("c", "Interviews", jan(8), "Area: hiring"),
         task("d", "Interviews", jan(11), "Area: Hiring", status: "completed"),
         task("e", "No focus", jan(6))]
    }

    /// What Google would hold after these writes.
    private func write(_ days: FocusDays, over tasks: [GoogleTask]) -> [GoogleTask] {
        var tasks = tasks, n = 0
        for write in days.writes(from: FocusDays(snapshot(tasks))) {
            switch write {
            case .add(_, let title, let day, let notes): n += 1; tasks.append(task("n\(n)", title, day, notes))
            case .update(let id, let title, let day, let notes):
                let i = tasks.firstIndex { $0.id == id }!
                tasks[i] = task(id, title, day, notes)
            case .delete(let id): tasks.removeAll { $0.id == id }
            }
        }
        return tasks
    }

    func testReadsTheList() {
        let p = shown(FocusDays(snapshot(sample)))
        XCTAssertEqual(p.focus(on: jan(4))?.label, "Copy week")
        XCTAssertEqual(p.focus(on: jan(4))?.id, p.focus(on: jan(5))?.id, "two days in a row are one focus")
        XCTAssertEqual(p.index.workstream(for: p.focus(on: jan(5))!)?.label, "Site", "the project's own name works too")
        XCTAssertNil(p.focus(on: jan(6)))
        XCTAssertNil(p.focus(on: jan(7)))
        XCTAssertEqual(p.focus(on: jan(8))?.end, jan(11), "a weekend in between does not split it, nor does ticking it off")
        XCTAssertNil(p.focus(on: jan(9)))
        XCTAssertEqual(p.legend.map(\.label), ["Site", "Hiring"])
        XCTAssertFalse(p.board.workstreams.contains { $0.label == "Admin" }, "removed")
        XCTAssertEqual(p.board.blackouts.map(\.label), ["Holidays"])
        XCTAssertEqual(p.nextMilestone?.date, jan(4))
        XCTAssertEqual(p.nextMilestone?.openSteps, 1)
    }

    func testTheListIsNotTasks() {
        let board = LiveBoard.compose(snapshot: snapshot(sample), plan: .empty, schedule: [])
        XCTAssertEqual(board.items.map(\.title).sorted(), ["Expenses", "Write copy"])
        XCTAssertFalse(board.workstreams.contains { $0.label == "Focus Days" })
    }

    func testAChangedDayIsNoLongerTheAssistants() {
        XCTAssertEqual(FocusDays(snapshot(sample)).entry(on: jan(4))?.planner, "Robin")
        for moved in [task("a", "Renamed on a phone", jan(4), sample[1].notes), task("a", "Copy week", jan(7), sample[1].notes)] {
            XCTAssertNil(FocusDays(snapshot([moved])).entries.first?.planner)
        }
        var days = FocusDays(snapshot(sample))
        days.set("Copy week", area: "Site", on: jan(4))
        XCTAssertNil(days.entry(on: jan(4))?.planner)
        XCTAssertEqual(days.entry(on: jan(4))?.detail, "https://example.com/draft", "other notes stay")
    }

    func testYoursWinsWhenADayHasTwo() {
        let planned = task("x", "Theirs", jan(4), "Planned by Robin: 2027-01-04 Theirs", updated: "2027-01-03T00:00:00Z")
        let mine = task("y", "Mine", jan(4), "Area: Site", updated: "2027-01-01T00:00:00Z")
        for tasks in [[planned, mine], [mine, planned]] {
            var days = FocusDays(snapshot(tasks))
            XCTAssertEqual(days.entry(on: jan(4))?.name, "Mine")
            days.set("Mine too", area: "Site", on: jan(4))
            XCTAssertEqual(write(days, over: tasks).map(\.title), ["Mine too"], "saving tidies up the other one")
        }
    }

    func testNoChangeWritesNothing() {
        let days = FocusDays(snapshot(sample))
        XCTAssertEqual(days.writes(from: days), [])
        XCTAssertEqual(FocusDays().writes(from: FocusDays()), [])
    }

    func testRenameMoveAndShorten() {
        var days = FocusDays(snapshot(sample))
        days.save("Copy", area: "Site", from: jan(5), to: jan(6), replacing: [jan(4), jan(5)], today: today)
        let after = write(days, over: sample)
        XCTAssertEqual(after.count, sample.count - 1, "the marked empty day is taken over")
        let p = shown(FocusDays(snapshot(after)))
        XCTAssertNil(p.focus(on: jan(4)))
        XCTAssertEqual(p.focus(on: jan(5))?.label, "Copy")
        XCTAssertEqual(p.focus(on: jan(6))?.label, "Copy")
        XCTAssertEqual(after.first { $0.id == "a" }?.notes, "Area: Site\nhttps://example.com/draft", "its notes move along")

        days = FocusDays(snapshot(sample))
        days.save("Copy", area: "Site", from: jan(4), to: jan(4), replacing: [jan(4), jan(5)], today: today)
        XCTAssertNil(FocusDays(snapshot(write(days, over: sample))).entry(on: jan(5)))
    }

    func testRangesSkipWeekendsAndKeptDays() {
        var days = FocusDays(snapshot([]))
        days.save("Long", area: "Site", from: jan(7), to: jan(12), keeping: [jan(8)], today: today)
        XCTAssertEqual(days.entries.map(\.day), [jan(7), jan(11), jan(12)])
        days.save("Weekend", area: "Site", from: jan(9), to: jan(9), today: today)
        XCTAssertEqual(shown(days).focus(on: jan(9))?.label, "Weekend", "a weekend chosen on purpose counts")
    }

    func testRemovingAFocusMarksItsDays() {
        var days = FocusDays(snapshot(sample))
        days.clear([jan(4), jan(5)], today: today)
        let after = FocusDays(snapshot(write(days, over: sample)))
        XCTAssertNil(shown(after).focus(on: jan(4)))
        XCTAssertEqual(after.entry(on: jan(4))?.title, "No focus")
        XCTAssertNil(after.entry(on: jan(4))?.planner, "so an assistant leaves it")
    }

    func testAreas() {
        var days = FocusDays(snapshot(sample))
        func area(_ label: String) -> Workstream { shown(days).board.workstreams.first { $0.label == label }! }
        days.change(area("Site"), label: "Web | shop", color: "#1FA97A")
        days.change(area("Hiring"), label: "People")
        days.restore(days.removedAreas[0])
        XCTAssertEqual(days.addArea("New", color: "#2F6FEB"), "mine:new")
        XCTAssertEqual(days.addArea("New", color: "#2F6FEB"), "mine:new 2")
        let after = FocusDays(snapshot(write(days, over: sample)))
        let p = shown(after)
        XCTAssertEqual(p.board.workstreams.map(\.label), ["Web / shop", "Admin", "People", "New", "New 2"])
        XCTAssertEqual(p.board.workstreams[0].color, "#1FA97A")
        for (day, label) in [(jan(4), "Web / shop"), (jan(5), "Web / shop"), (jan(8), "People")] {
            XCTAssertEqual(p.index.workstream(for: p.focus(on: day)!)?.label, label)
        }
        XCTAssertTrue(after.settingsNotes.hasSuffix("A line somebody added"))
        XCTAssertEqual(after.breaks.count, 1)

        days = after
        days.remove(area("People"), today: today)
        days.remove(area("Web / shop"), today: today)
        let removed = shown(FocusDays(snapshot(write(days, over: write(after, over: sample)))))
        XCTAssertEqual(removed.board.workstreams.map(\.label), ["Admin", "New", "New 2"])
        XCTAssertNil(removed.focus(on: jan(4)))
        XCTAssertEqual(removed.board.items.count, 2, "its tasks stay")
    }

    func testAnUnknownOrMissingAreaStillShows() {
        let p = shown(FocusDays(snapshot([task("a", "From a phone", jan(4)), task("b", "Visit", jan(5), "Area: Travel")])))
        XCTAssertEqual(p.index.workstream(for: p.focus(on: jan(4))!)?.label, "Other")
        XCTAssertEqual(p.index.workstream(for: p.focus(on: jan(5))!)?.label, "Travel")
    }

    func testStartingTheListKeepsWhatIsShown() {
        let plan = Board(workstreams: [Workstream(id: "site", label: "Website", color: "#D4492F", sourceParentId: "p-site", order: 1)],
                         spans: [Span(id: "x", label: "Copy", workstreamId: "site", start: jan(4), end: jan(5), stepItemIds: ["gt:t1"])],
                         blackouts: [Blackout(start: today, end: jan(1), label: "Holidays")])
        let before = shown(FocusDays(), plan: plan)
        XCTAssertEqual(before.focus(on: jan(5))?.id, "x")
        let days = FocusDays(snapshot(write(FocusDays(startingFrom: before), over: [])))
        let after = shown(days)                                            // no plan file on this computer
        for cell in before.cells {
            XCTAssertEqual(after.focus(on: cell.date)?.label, before.focus(on: cell.date)?.label)
        }
        XCTAssertEqual(after.cells.map(\.focusHex), before.cells.map(\.focusHex))
        XCTAssertEqual(after.board.blackouts.map(\.label), ["Holidays"])
        XCTAssertEqual(days.entry(on: jan(4))?.planner, "FocusBoard", "an assistant may still plan these")
    }

    func testIdsAreTakenOver() {
        var days = FocusDays(snapshot([]))
        days.set("New", area: "Site", on: jan(4))
        guard case .add(let key, _, _, _)? = days.writes(from: FocusDays(snapshot([]))).first else { return XCTFail() }
        days.adopt("real", for: key)
        XCTAssertEqual(days.entries.map(\.id), ["real"])
        XCTAssertEqual(days.writes(from: days), [])
    }
}
