//
//  BoardTests.swift
//  FocusBoardKitTests
//
//  The data contract, the sample board, the merge rules and the palette.
//

import XCTest
@testable import FocusBoardKit

final class BoardDecodingTests: XCTestCase {

    func testUnknownFieldsAreIgnored() throws {
        let json = """
        {"schemaVersion":1,"somethingNew":{"nested":true},
         "items":[{"id":"a","title":"A","workstreamId":"w","due":"2027-01-08",
                   "kind":"task","status":"open","futureField":42}]}
        """.data(using: .utf8)!
        let board = try BoardStore.decode(json)
        XCTAssertEqual(board.items.count, 1)
        XCTAssertEqual(board.items[0].due, CalendarDate(year: 2027, month: 1, day: 8))
    }

    func testUnknownEnumCasesFailSoft() throws {
        let json = """
        {"items":[{"id":"a","title":"A","workstreamId":"w","kind":"epic","status":"snoozed"}],
         "spans":[{"id":"s","label":"S","workstreamId":"w","start":"2027-01-01","end":"2027-01-05",
                   "confidence":"guessed"}],
         "sources":[{"id":"x","label":"X","status":"on fire"}]}
        """.data(using: .utf8)!
        let board = try BoardStore.decode(json)
        XCTAssertEqual(board.items[0].kind, .unknown)
        XCTAssertEqual(board.items[0].status, .unknown)
        XCTAssertEqual(board.sources[0].status, .unknown)
        // An unrecognised confidence must never read as confirmed.
        XCTAssertEqual(board.spans[0].confidence, .proposed)
    }

    func testMissingOptionalFieldsAreNotErrors() throws {
        let json = #"{"items":[{"id":"a","workstreamId":"w"}]}"#.data(using: .utf8)!
        let board = try BoardStore.decode(json)
        XCTAssertEqual(board.items[0].title, "(untitled)")
        XCTAssertNil(board.items[0].due)
        XCTAssertEqual(board.items[0].status, .open)
    }

    func testAMissingOrCorruptFileIsNilRatherThanACrash() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("focusboard-\(UUID().uuidString).json")
        XCTAssertNil(BoardStore.load(from: url))
        try Data("{ this is not json".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(BoardStore.load(from: url))
    }

    func testSaveAndLoadRoundTrip() throws {
        let board = Board(
            generatedAt: Date(),
            timeZone: "America/Los_Angeles",
            workstreams: [Workstream(id: "w", label: "W", glyph: "🔵", color: "#2F6FEB", order: 1)],
            items: [Item(id: "a", title: "A", workstreamId: "w",
                         due: CalendarDate(year: 2027, month: 1, day: 8), spanId: "s")],
            spans: [Span(id: "s", label: "S", workstreamId: "w",
                         start: CalendarDate(year: 2027, month: 1, day: 1),
                         end: CalendarDate(year: 2027, month: 1, day: 8),
                         stepItemIds: ["a"])],
            blackouts: [Blackout(start: CalendarDate(year: 2026, month: 12, day: 24),
                                 end: CalendarDate(year: 2027, month: 1, day: 1), label: "Holidays")]
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("focusboard-rt-\(UUID().uuidString).json")
        try BoardStore.save(board, to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600, "a plan is private")
        let reloaded = try XCTUnwrap(BoardStore.load(from: url))
        XCTAssertEqual(reloaded.items, board.items)
        XCTAssertEqual(reloaded.spans, board.spans)
        XCTAssertEqual(reloaded.blackouts, board.blackouts)
        XCTAssertEqual(reloaded.workstreams, board.workstreams)
    }
}

// MARK: - The sample board

final class SampleBoardTests: XCTestCase {

    private func sample() throws -> Board {
        let board = BoardStore.sample()
        XCTAssertFalse(board.isEmpty)
        return board
    }

    func testSampleLoadsCleanly() throws {
        let board = try sample()
        XCTAssertEqual(board.schemaVersion, 1)
        XCTAssertEqual(board.workstreams.count, 6)
        XCTAssertEqual(board.spans.count, 6)
        XCTAssertEqual(board.blackouts.count, 1)
        XCTAssertGreaterThan(board.items.count, 30)
        XCTAssertEqual(board.validate(), [], "the sample must be structurally clean")
    }

    /// One item can be a step of
    /// two different spans, while its `spanId` names only one of them.
    func testItemGatingTwoDeliverablesIsFoundByBoth() throws {
        let board = try sample()
        let index = BoardIndex(board: board)
        let sharedStep = "gt:c2FtcGxlZDIyNTljNzRlZg"

        let item = try XCTUnwrap(index.item(sharedStep))
        XCTAssertEqual(item.spanId, "span:offsite-deck", "its primary span")

        let gating = Set(index.spanIds(gatedBy: sharedStep))
        XCTAssertEqual(gating, ["span:offsite-deck", "span:design-handoff"],
                       "both deliverables must know it gates them")

        // And it appears under each, not only the primary one.
        for spanId in gating {
            let span = try XCTUnwrap(index.span(spanId))
            XCTAssertTrue(index.steps(of: span).contains { $0.id == sharedStep },
                          "\(spanId) lost its step")
        }
    }

    /// A span with no milestone item still has a usable milestone date.
    func testSpanWithoutMilestoneItemFallsBackToItsEnd() throws {
        let board = try sample()
        let index = BoardIndex(board: board)
        let span = try XCTUnwrap(index.span("span:reliability-review"))
        XCTAssertNil(span.milestoneItemId)
        XCTAssertEqual(index.milestoneDate(of: span), span.end)
    }

    func testProposedAndConfirmedSpansBothExistInTheSample() throws {
        let board = try sample()
        XCTAssertTrue(board.spans.contains { $0.confidence == .proposed })
        XCTAssertTrue(board.spans.contains { $0.confidence == .confirmed })
    }

    func testUndatedItemIsCounted() throws {
        let board = try sample()
        let index = BoardIndex(board: board)
        let undated = index.undatedOpenItems()
        XCTAssertEqual(undated.count, 1)
        XCTAssertEqual(undated.first?.id, "gt:c2FtcGxlYTA2YTU1ZWQ4MA")
    }

    func testEveryItemBelongsToAKnownWorkstreamAndEverySpanStepResolves() throws {
        let board = try sample()
        let index = BoardIndex(board: board)
        for item in board.items {
            XCTAssertNotNil(index.workstream(for: item), "\(item.id) has no workstream")
        }
        for span in board.spans {
            XCTAssertEqual(index.steps(of: span).count, span.stepItemIds.count,
                           "\(span.id) has unresolvable steps")
        }
    }
}

// MARK: - Merge precedence 

final class MergeTests: XCTestCase {

    private func googleTasksBoard() -> Board {
        Board(
            generatedAt: Date(),
            sources: [Source(id: Merge.SourceID.googleTasks, label: "Google Tasks",
                             fetchedAt: Date(), status: .ok, itemCount: 2)],
            workstreams: [Workstream(id: "w", label: "Website relaunch", glyph: "🔵",
                                     color: "#000000", order: 99)],
            items: [
                Item(id: "a", title: "Real title", workstreamId: "w",
                     due: CalendarDate(year: 2027, month: 1, day: 8),
                     kind: .task, status: .done, note: "GT note"),
                Item(id: "b", title: "Unplanned work", workstreamId: "w",
                     due: CalendarDate(year: 2027, month: 1, day: 9)),
            ]
        )
    }

    private func planBoard() -> Board {
        Board(
            generatedAt: Date(),
            workstreams: [Workstream(id: "w", label: "Site", color: "#2F6FEB", order: 1)],
            items: [
                Item(id: "a", title: "Stale plan title", workstreamId: "w",
                     due: CalendarDate(year: 2027, month: 1, day: 20),
                     kind: .milestone, status: .open, note: "Plan note", spanId: "s"),
                Item(id: "c", title: "Planned, not yet in Google Tasks", workstreamId: "w",
                     due: CalendarDate(year: 2027, month: 1, day: 12), spanId: "s"),
            ],
            spans: [Span(id: "s", label: "Deliverable", workstreamId: "w",
                         start: CalendarDate(year: 2027, month: 1, day: 1),
                         end: CalendarDate(year: 2027, month: 1, day: 20),
                         milestoneItemId: "a", stepItemIds: ["a", "c"])],
            blackouts: [Blackout(start: CalendarDate(year: 2026, month: 12, day: 24),
                                 end: CalendarDate(year: 2027, month: 1, day: 1), label: "Holidays")]
        )
    }

    /// Marking a task complete in the mobile app must not be overwritten
    /// by the next plan-file sync.
    func testGoogleTasksWinsOnTitleDueAndStatus() {
        let merged = Merge.board(googleTasks: googleTasksBoard(), planFile: planBoard())
        let a = merged.items.first { $0.id == "a" }!
        XCTAssertEqual(a.title, "Real title")
        XCTAssertEqual(a.due, CalendarDate(year: 2027, month: 1, day: 8))
        XCTAssertEqual(a.status, .done, "a completed task must stay completed")
    }

    func testPlanFileWinsOnStructure() {
        let merged = Merge.board(googleTasks: googleTasksBoard(), planFile: planBoard())
        let a = merged.items.first { $0.id == "a" }!
        XCTAssertEqual(a.kind, .milestone)
        XCTAssertEqual(a.spanId, "s")
        XCTAssertEqual(merged.spans.count, 1)
        XCTAssertEqual(merged.blackouts.count, 1)

        let workstream = merged.workstreams[0]
        XCTAssertEqual(workstream.color, "#2F6FEB", "colour is the plan file's")
        XCTAssertEqual(workstream.order, 1, "so is order")
        XCTAssertEqual(workstream.label, "Website relaunch", "but the name is Google Tasks'")
        XCTAssertEqual(workstream.glyph, "🔵")
    }

    func testNotePrefersGoogleTasksAndFallsBackToThePlan() {
        let gt = Board(items: [Item(id: "a", title: "A", workstreamId: "w", due: nil, note: nil)])
        let plan = Board(items: [Item(id: "a", title: "A", workstreamId: "w", due: nil, note: "Plan note")])
        let merged = Merge.board(googleTasks: gt, planFile: plan)
        XCTAssertEqual(merged.items[0].note, "Plan note")

        let gtWithNote = Board(items: [Item(id: "a", title: "A", workstreamId: "w", due: nil, note: "GT note")])
        XCTAssertEqual(Merge.board(googleTasks: gtWithNote, planFile: plan).items[0].note, "GT note")
    }

    func testPlanOnlyItemSurvivesAndIsFlagged() {
        let merged = Merge.board(googleTasks: googleTasksBoard(), planFile: planBoard())
        let c = merged.items.first { $0.id == "c" }!
        XCTAssertEqual(c.source, Merge.SourceID.planFile,
                       "so it can be drawn as not yet filed")
    }

    func testUnplannedGoogleTasksItemSurvivesWithNoSpan() {
        let merged = Merge.board(googleTasks: googleTasksBoard(), planFile: planBoard())
        let b = merged.items.first { $0.id == "b" }!
        XCTAssertNil(b.spanId, "unplanned work must not be invisible")
        XCTAssertEqual(b.source, Merge.SourceID.googleTasks)
    }

    func testStepIdsThatNoLongerResolveArePruned() {
        let plan = Board(
            items: [],
            spans: [Span(id: "s", label: "S", workstreamId: "w",
                         start: CalendarDate(year: 2027, month: 1, day: 1),
                         end: CalendarDate(year: 2027, month: 1, day: 5),
                         milestoneItemId: "gone", stepItemIds: ["gone", "also-gone"])]
        )
        let merged = Merge.board(googleTasks: Board(), planFile: plan)
        XCTAssertEqual(merged.spans[0].stepItemIds, [])
        XCTAssertNil(merged.spans[0].milestoneItemId)
        XCTAssertTrue(merged.validate().allSatisfy { $0.kind != "dangling-step" && $0.kind != "dangling-milestone" },
                      "pruning is what removes these warnings")
    }

    func testEitherSourceMissingIsSurvivable() {
        XCTAssertFalse(Merge.board(googleTasks: googleTasksBoard(), planFile: nil).items.isEmpty)
        XCTAssertFalse(Merge.board(googleTasks: nil, planFile: planBoard()).items.isEmpty)
        XCTAssertTrue(Merge.board(googleTasks: nil, planFile: nil).isEmpty)
    }
}

// MARK: - Palette

final class PaletteTests: XCTestCase {

    func testHexParsing() {
        XCTAssertEqual(Palette.RGB(hex: "#FFFFFF"), Palette.RGB(r: 1, g: 1, b: 1))
        XCTAssertEqual(Palette.RGB(hex: "000000"), Palette.RGB(r: 0, g: 0, b: 0))
        XCTAssertEqual(Palette.RGB(hex: "#FFF"), Palette.RGB(r: 1, g: 1, b: 1))
        XCTAssertNil(Palette.RGB(hex: "nope"))
        XCTAssertNil(Palette.RGB(hex: ""))
    }

    private let colours = ["#2F6FEB", "#1FA97A", "#D4492F", "#7B5BD6", "#B8469E", "#7A8899", "#C08A2E"]

    func testColoursSurviveTheDarkModeLift() throws {
        for hex in colours {
            let rgb = try XCTUnwrap(Palette.RGB(hex: hex), hex)
            let lifted = rgb.liftedForDarkBackground()
            XCTAssertGreaterThan(lifted.luminance, rgb.luminance,
                                 "\(hex) must get brighter for dark mode, not darker")
            for channel in [lifted.r, lifted.g, lifted.b] {
                XCTAssertTrue((0...1).contains(channel), "\(hex) channel out of range")
            }
        }
    }

    func testWorkstreamWithoutAUsableColourIsGrey() {
        let unknown = Workstream(id: "mystery", label: "?", color: "not-a-colour")
        XCTAssertEqual(Palette.hex(for: unknown), Palette.fallbackHex)
        XCTAssertEqual(Palette.hex(for: nil), Palette.fallbackHex)
    }

    func testHueIsPreservedAcrossAppearances() {
        for hex in colours {
            let rgb = Palette.RGB(hex: hex)!
            let hue = Palette.HSB(rgb).hue
            let liftedHue = Palette.HSB(rgb.liftedForDarkBackground()).hue
            XCTAssertEqual(hue, liftedHue, accuracy: 1.0,
                           "dark mode must lift the colour, not change it")
        }
    }
}
