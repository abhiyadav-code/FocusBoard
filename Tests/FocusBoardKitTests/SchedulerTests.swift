//
//  SchedulerTests.swift
//  FocusBoardKitTests
//
//  What happens when the calendar is not telling the truth yet.
//
//  Calendar.app's copy of an Exchange account lags, so the interesting cases
//  here are not "is the arithmetic right" — `PlannerTests` covers that — but
//  "what does this do when the read it acted on was already out of date".
//

import XCTest
@testable import FocusBoardKit

/// A calendar whose answers change between calls.
///
/// `busyByDay` is what it reports now; `arrivesOnRefresh` is what a sync is
/// about to add. Calling `refresh()` moves the second into the first, which is
/// exactly the race the scheduler exists to lose safely.
private actor FakeCalendar: CalendarBridge {

    var busyByDay: [CalendarDate: [BusyInterval]]
    var arrivesOnRefresh: [CalendarDate: [BusyInterval]]
    private(set) var refreshCount = 0
    private(set) var created: [TimeBlock] = []
    private(set) var removed: [String] = []
    var failCreateWith: CalendarBridgeError?
    var removeFailsAsMissing = false

    init(busyByDay: [CalendarDate: [BusyInterval]] = [:],
         arrivesOnRefresh: [CalendarDate: [BusyInterval]] = [:]) {
        self.busyByDay = busyByDay
        self.arrivesOnRefresh = arrivesOnRefresh
    }

    nonisolated var access: CalendarAccess { get async { .granted } }

    nonisolated func requestAccess() async -> CalendarAccess { .granted }

    func refresh() async {
        refreshCount += 1
        for (day, intervals) in arrivesOnRefresh {
            busyByDay[day, default: []].append(contentsOf: intervals)
        }
        arrivesOnRefresh = [:]
    }

    func busy(on day: CalendarDate) async throws -> [BusyInterval] {
        busyByDay[day] ?? []
    }

    func create(block: TimeBlock, title: String, notes: String?) async throws -> String {
        if let failCreateWith { throw failCreateWith }
        created.append(block)
        return "ext-\(block.id)"
    }

    func remove(externalId: String) async throws {
        if removeFailsAsMissing { throw CalendarBridgeError.eventNotFound(externalId) }
        removed.append(externalId)
    }
}

final class SchedulerTests: XCTestCase {

    /// A Tuesday.
    private let day = CalendarDate(year: 2026, month: 12, day: 29)

    private func busy(_ fromHour: Int, _ toHour: Int, allDay: Bool = false) -> BusyInterval {
        BusyInterval(range: ClockRange(start: ClockTime(hour: fromHour),
                                       end: ClockTime(hour: toHour)),
                     isAllDay: allDay)
    }

    // MARK: Proposing

    func testProposalPullsBeforeItReads() async throws {
        let fake = FakeCalendar()
        let scheduler = BlockScheduler(bridge: fake)
        _ = try await scheduler.propose(itemId: "t1", spanId: nil, on: day, durationMinutes: 120)
        let count = await fake.refreshCount
        XCTAssertEqual(count, 1, "a read taken without pulling first is the bug this prevents")
    }

    func testProposalSeesAMeetingThatArrivesWithTheSync() async throws {
        // Before the pull the morning looks free; the 09:00 stand-up has not
        // landed in Calendar.app yet.
        let fake = FakeCalendar(arrivesOnRefresh: [day: [busy(9, 11)]])
        let scheduler = BlockScheduler(bridge: fake)
        let block = try await scheduler.propose(itemId: "t1", spanId: nil, on: day,
                                                durationMinutes: 120)
        XCTAssertEqual(block?.range.label, "11:00–13:00",
                       "the proposal must be built on the pulled calendar, not the stale one")
    }

    func testProposalIsNotWrittenAnywhere() async throws {
        let fake = FakeCalendar()
        let scheduler = BlockScheduler(bridge: fake)
        _ = try await scheduler.propose(itemId: "t1", spanId: nil, on: day, durationMinutes: 60)
        let created = await fake.created
        XCTAssertTrue(created.isEmpty)
    }

    func testProposalRespectsBlocksThisAppHasAlreadyMade() async throws {
        let fake = FakeCalendar()
        let scheduler = BlockScheduler(bridge: fake)
        let block = try await scheduler.propose(
            itemId: "t2", spanId: nil, on: day, durationMinutes: 60,
            alreadyBlocked: [busy(9, 12)]
        )
        XCTAssertEqual(block?.range.label, "12:00–13:00")
    }

    func testAFullDayProposesNothing() async throws {
        let fake = FakeCalendar(busyByDay: [day: [busy(9, 18)]])
        let scheduler = BlockScheduler(bridge: fake)
        let block = try await scheduler.propose(itemId: "t1", spanId: nil, on: day,
                                                durationMinutes: 60)
        XCTAssertNil(block)
    }

    func testRescheduleTakesTheFirstThemedDayWithRoom() async throws {
        let tomorrow = day.adding(days: 1)
        let fake = FakeCalendar(busyByDay: [day: [busy(9, 18)]])
        let scheduler = BlockScheduler(bridge: fake)
        let block = try await scheduler.proposeOnFirstAvailable(
            itemId: "t1", spanId: "s1", days: [day, tomorrow], durationMinutes: 120
        )
        XCTAssertEqual(block?.day, tomorrow)
        XCTAssertEqual(block?.spanId, "s1")
    }

    // MARK: Committing

    func testCommitWritesAndRecordsTheCalendarsId() async throws {
        let fake = FakeCalendar()
        let scheduler = BlockScheduler(bridge: fake)
        let maybeProposed = try await scheduler.propose(
            itemId: "t1", spanId: nil, on: day, durationMinutes: 120)
        let proposed = try XCTUnwrap(maybeProposed)

        let committed = try await scheduler.commit(proposed, title: "Pricing page concept")
        XCTAssertEqual(committed.state, .committed)
        XCTAssertEqual(committed.externalId, "ext-\(proposed.id)")
        let created = await fake.created
        XCTAssertEqual(created.count, 1)
    }

    /// The case this whole file is about.
    func testCommitRefusesASlotTakenSinceItWasProposed() async throws {
        let fake = FakeCalendar()
        let scheduler = BlockScheduler(bridge: fake)
        let maybeProposed = try await scheduler.propose(
            itemId: "t1", spanId: nil, on: day, durationMinutes: 120)
        let proposed = try XCTUnwrap(maybeProposed)
        XCTAssertEqual(proposed.range.label, "09:00–11:00")

        // A meeting that was always on the server finishes syncing.
        await MainActor.run {}
        let late = busy(10, 11)
        await fake.setArriving([day: [late]])

        do {
            _ = try await scheduler.commit(proposed, title: "Pricing page concept")
            XCTFail("a block must not be written over a meeting that arrived late")
        } catch let error as CalendarBridgeError {
            XCTAssertEqual(error, .slotNoLongerFree(proposed.range))
        }
        let created = await fake.created
        XCTAssertTrue(created.isEmpty, "nothing may reach the calendar on this path")
    }

    func testCommitIgnoresAnAllDayMarkerInTheWay() async throws {
        // An out-of-office notice is not a reason to refuse the block.
        let fake = FakeCalendar(busyByDay: [day: [busy(0, 24, allDay: true)]])
        let scheduler = BlockScheduler(bridge: fake)
        let block = TimeBlock(itemId: "t1", day: day,
                              range: ClockRange(start: ClockTime(hour: 10),
                                                end: ClockTime(hour: 12)))
        let committed = try await scheduler.commit(block, title: "Paper")
        XCTAssertEqual(committed.state, .committed)
    }

    func testCommitPullsBeforeChecking() async throws {
        let fake = FakeCalendar()
        let scheduler = BlockScheduler(bridge: fake)
        let block = TimeBlock(itemId: "t1", day: day,
                              range: ClockRange(start: ClockTime(hour: 10),
                                                end: ClockTime(hour: 12)))
        _ = try await scheduler.commit(block, title: "Paper")
        let count = await fake.refreshCount
        XCTAssertEqual(count, 1)
    }

    func testABackendFailureDoesNotLeaveABlockLookingCommitted() async throws {
        let fake = FakeCalendar()
        await fake.setFailCreate(.backendFailure("Exchange said no"))
        let scheduler = BlockScheduler(bridge: fake)
        let block = TimeBlock(itemId: "t1", day: day,
                              range: ClockRange(start: ClockTime(hour: 10),
                                                end: ClockTime(hour: 12)))
        do {
            _ = try await scheduler.commit(block, title: "Paper")
            XCTFail("expected the backend failure to surface")
        } catch let error as CalendarBridgeError {
            XCTAssertEqual(error, .backendFailure("Exchange said no"))
        }
        XCTAssertEqual(block.state, .proposed, "the caller's copy stays proposed")
    }

    // MARK: Withdrawing

    func testWithdrawRemovesByTheCalendarsId() async throws {
        let fake = FakeCalendar()
        let scheduler = BlockScheduler(bridge: fake)
        var block = TimeBlock(itemId: "t1", day: day,
                              range: ClockRange(start: ClockTime(hour: 10),
                                                end: ClockTime(hour: 12)))
        block.externalId = "ext-1"
        try await scheduler.withdraw(block)
        let removed = await fake.removed
        XCTAssertEqual(removed, ["ext-1"])
    }

    func testWithdrawingSomethingAlreadyGoneIsNotAnError() async throws {
        let fake = FakeCalendar()
        await fake.setRemoveFailsAsMissing(true)
        let scheduler = BlockScheduler(bridge: fake)
        var block = TimeBlock(itemId: "t1", day: day,
                              range: ClockRange(start: ClockTime(hour: 10),
                                                end: ClockTime(hour: 12)))
        block.externalId = "ext-gone"
        try await scheduler.withdraw(block)
    }

    func testWithdrawingAProposalTouchesNothing() async throws {
        let fake = FakeCalendar()
        let scheduler = BlockScheduler(bridge: fake)
        try await scheduler.withdraw(TimeBlock(itemId: "t1", day: day,
                                               range: ClockRange(start: ClockTime(hour: 10),
                                                                 end: ClockTime(hour: 12))))
        let removed = await fake.removed
        XCTAssertTrue(removed.isEmpty)
    }

    // MARK: Clashes after the fact

    func testAMeetingBookedOverABlockIsReported() async throws {
        let fake = FakeCalendar(busyByDay: [day: [busy(11, 12)]])
        let scheduler = BlockScheduler(bridge: fake)
        var block = TimeBlock(itemId: "t1", day: day,
                              range: ClockRange(start: ClockTime(hour: 10),
                                                end: ClockTime(hour: 13)),
                              state: .committed)
        block.externalId = "ext-1"

        let clashes = try await scheduler.clashes(among: [block])
        XCTAssertEqual(clashes.count, 1)
        XCTAssertEqual(clashes.first?.remainingMinutes, 120,
                       "three hours less the hour booked over it")
    }

    func testAnUntouchedBlockIsNotAClash() async throws {
        let fake = FakeCalendar(busyByDay: [day: [busy(14, 15)]])
        let scheduler = BlockScheduler(bridge: fake)
        let block = TimeBlock(itemId: "t1", day: day,
                              range: ClockRange(start: ClockTime(hour: 10),
                                                end: ClockTime(hour: 13)),
                              state: .committed)
        let clashes = try await scheduler.clashes(among: [block])
        XCTAssertTrue(clashes.isEmpty)
    }

    func testAnAllDayMarkerIsNotAClash() async throws {
        let fake = FakeCalendar(busyByDay: [day: [busy(0, 24, allDay: true)]])
        let scheduler = BlockScheduler(bridge: fake)
        let block = TimeBlock(itemId: "t1", day: day,
                              range: ClockRange(start: ClockTime(hour: 10),
                                                end: ClockTime(hour: 13)),
                              state: .committed)
        let clashes = try await scheduler.clashes(among: [block])
        XCTAssertTrue(clashes.isEmpty)
    }

    func testDeadBlocksAreNotChecked() async throws {
        let fake = FakeCalendar(busyByDay: [day: [busy(10, 13)]])
        let scheduler = BlockScheduler(bridge: fake)
        let block = TimeBlock(itemId: "t1", day: day,
                              range: ClockRange(start: ClockTime(hour: 10),
                                                end: ClockTime(hour: 13)),
                              state: .missed)
        let clashes = try await scheduler.clashes(among: [block])
        XCTAssertTrue(clashes.isEmpty)
    }

    func testOverlappingMeetingsAreNotDoubleCountedAgainstABlock() async throws {
        // Two meetings over the same block, overlapping each other.
        let fake = FakeCalendar(busyByDay: [day: [busy(10, 12), busy(11, 13)]])
        let scheduler = BlockScheduler(bridge: fake)
        let block = TimeBlock(itemId: "t1", day: day,
                              range: ClockRange(start: ClockTime(hour: 10),
                                                end: ClockTime(hour: 14)),
                              state: .committed)
        let found = try await scheduler.clashes(among: [block])
        let clash = try XCTUnwrap(found.first)
        XCTAssertEqual(clash.remainingMinutes, 60,
                       "10:00–13:00 is taken once, not twice")
    }

    func testClashesPullOncePerDayNotPerBlock() async throws {
        let fake = FakeCalendar()
        let scheduler = BlockScheduler(bridge: fake)
        let blocks = (0..<3).map {
            TimeBlock(id: "b\($0)", itemId: "t\($0)", day: day,
                      range: ClockRange(start: ClockTime(hour: 9 + $0 * 2),
                                        end: ClockTime(hour: 10 + $0 * 2)),
                      state: .committed)
        }
        _ = try await scheduler.clashes(among: blocks)
        let count = await fake.refreshCount
        XCTAssertEqual(count, 1)
    }
}

// Setters, so the tests can change the fake's mind mid-flight.
private extension FakeCalendar {
    func setArriving(_ value: [CalendarDate: [BusyInterval]]) { arrivesOnRefresh = value }
    func setFailCreate(_ value: CalendarBridgeError?) { failCreateWith = value }
    func setRemoveFailsAsMissing(_ value: Bool) { removeFailsAsMissing = value }
}
