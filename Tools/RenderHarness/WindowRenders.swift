//
//  WindowRenders.swift
//  RenderHarness
//
//  Snapshots the app window at the sizes a person drags it to. Hosted in a real
//  off-screen window, because `ImageRenderer` skips scroll views.
//

import AppKit
import SwiftUI
import FocusBoardKit
import FocusBoardViews

@MainActor
enum WindowRenders {

    static let sizes: [(String, CGFloat, CGFloat)] = [
        ("min", 520, 480), ("narrow-tall", 520, 900), ("small", 720, 480),
        ("third", 854, 1100), ("default", 1120, 720), ("half", 1280, 900), ("full", 2560, 1410),
    ]

    static func run(sample: Board, into directory: URL) throws {
        let day = CalendarDate(year: 2026, month: 12, day: 30)
        func meeting(_ id: String, _ title: String, _ start: String, _ end: String,
                     _ kind: ScheduleKind = .meeting) -> ScheduleEntry {
            func clock(_ s: String) -> ClockTime {
                let p = s.split(separator: ":").compactMap { Int($0) }
                return ClockTime(hour: p[0], minute: p[1])
            }
            return ScheduleEntry(id: id, title: title, date: day,
                                 range: ClockRange(start: clock(start), end: clock(end)),
                                 kind: kind, workstreamId: kind == .focus ? "website" : nil)
        }
        let schedule = [
            meeting("a", "Draft pricing concept", "10:30", "12:00", .focus),
            meeting("b", "Weekly sync", "13:00", "14:00"),
            meeting("c", "Overlapping review", "13:30", "14:30"),
            meeting("d", "Quick check-in", "15:00", "15:15"),
            ScheduleEntry(id: "e", title: "School pickup", date: day,
                          range: ClockRange(start: ClockTime(hour: 15, minute: 30), end: ClockTime(hour: 16, minute: 30)),
                          kind: .meeting, colorHex: "#34C759", calendarTitle: "Family"),
            ScheduleEntry(id: "f", title: "Grandma’s birthday", date: day,
                          range: ClockRange(start: ClockTime(hour: 0), end: ClockTime(hour: 24)),
                          kind: .meeting, isAllDay: true, colorHex: "#FF2D55", calendarTitle: "Family"),
        ]
        let calendars = CalendarChoice.applying(saved: ["w", "f", "s"], to: [
            CalendarChoice(id: "w", title: "Calendar", account: "Work (Exchange)", colorHex: "#FF9500", isWork: true),
            CalendarChoice(id: "g", title: "Personal", account: "Google", colorHex: "#4285F4", isWork: false),
            CalendarChoice(id: "f", title: "Family", account: "Google", colorHex: "#34C759", isWork: false),
            CalendarChoice(id: "h", title: "Home", account: "iCloud", colorHex: "#AF52DE", isWork: false),
            CalendarChoice(id: "s", title: "School", account: "iCloud", colorHex: "#FF2D55", isWork: false),
        ])
        var board = Board(workstreams: sample.workstreams, items: sample.items, spans: sample.spans,
                          blackouts: sample.blackouts, schedule: schedule)
        // Your own data instead of the sample, for judging a design. Keep the
        // pictures out of the repository.
        let environment = ProcessInfo.processInfo.environment
        var focusDays = FocusDays()
        if let tasks = environment["FOCUSBOARD_TASKS"], let planFile = environment["FOCUSBOARD_PLAN"],
           let plan = BoardStore.load(from: URL(fileURLWithPath: planFile)) {
            let snapshot = try JSONDecoder().decode(GoogleTasksSnapshot.self,
                                                    from: Data(contentsOf: URL(fileURLWithPath: tasks)))
            focusDays = FocusDays(snapshot)
            board = focusDays.applied(to: LiveBoard.compose(snapshot: snapshot, plan: plan, schedule: plan.schedule))
        }
        let p = FocusPresentation(board: board, today: day, clock: ClockTime(hour: 12, minute: 45))

        _ = NSApplication.shared
        let picker = NSHostingView(rootView: CalendarSettings(calendars: calendars, allowed: true, allow: {}, set: { _, _ in }))
        picker.frame = NSRect(origin: .zero, size: picker.fittingSize)
        let holder = NSWindow(contentRect: picker.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        holder.isReleasedWhenClosed = false
        holder.contentView = picker
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        if let rep = picker.bitmapImageRepForCachingDisplay(in: picker.bounds) {
            picker.cacheDisplay(in: picker.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?
                .write(to: directory.appendingPathComponent("settings.png"))
        }
        // Monday in the schedule, with one task just ticked off.
        let monday = CalendarDate(year: 2027, month: 1, day: 4)
        let ticked = p.top3.first
        var after = BoardStatus(tasks: .synced(Date()), calendar: .ok)
        if let ticked {
            after.done = [ticked.id]
            after.notice = BoardStatus.Notice("Done: \(ticked.title)", action: "Undo")
        }
        let moved = AppBoardView(presentation: p, scheduleDay: monday, status: after, actions: BoardActions())
        try draw(moved, width: 2560, height: 1410, dark: false, file: "window-full-monday.png", into: directory)

        // The card a click on a task shows. A real popover is its own window, which
        // a snapshot cannot see, so it is laid over the board here.
        let clicked = p.nextMilestone.flatMap { p.index.milestone(of: $0.span) } ?? p.top3.first
        if let clicked {
            let board = AppBoardView(presentation: p, status: BoardStatus(tasks: .synced(Date()), calendar: .ok),
                                     actions: BoardActions())
                .overlay(alignment: .topLeading) { card(clicked, p).offset(x: 1390, y: 330) }
            try draw(board, width: 2560, height: 1410, dark: false, file: "window-full-card.png", into: directory)
        }
        if let linked = p.board.items.first(where: { $0.note?.contains("https://") == true && ($0.due ?? day) > day }) {
            let framed = card(linked, p).padding(30).background(Color.white)
            let size = NSHostingView(rootView: framed).fittingSize
            try draw(framed, width: size.width, height: size.height, dark: false, file: "card-link.png", into: directory)
        }

        // Changing the focus: the two editors, and the board after a change.
        let synced = BoardStatus(tasks: .synced(Date()), calendar: .ok)
        let full = AppBoardView(presentation: p, status: synced, actions: BoardActions())
        try draw(full.overlay(alignment: .topLeading) {
            raised(FocusEditor(day: day, presentation: p, dark: false) {}).offset(x: 1130, y: 260)
        }, width: 2560, height: 1410, dark: false, file: "focus-editor.png", into: directory)
        try draw(full.overlay(alignment: .bottomLeading) {
            raised(AreasEditor(presentation: p, dark: false)).offset(x: 560, y: -150)
        }, width: 2560, height: 1410, dark: false, file: "areas-editor.png", into: directory)
        if let focus = p.focus(on: day) {
            var days = focusDays.isInUse ? focusDays : FocusDays(startingFrom: p)
            days.addArea("Your new area", color: "#E0701B")
            days.save("Your new text", area: p.index.workstream(for: focus)?.label ?? "", from: day,
                      to: day.adding(days: 1), replacing: p.days(showing: focus.id), today: day)
            days.save("A focus you added", area: "Your new area", from: monday, to: monday.adding(days: 1), today: day)
            var changed = synced
            changed.notice = BoardStatus.Notice("Focus saved: Your new text", action: "Undo")
            let after = FocusPresentation(board: days.applied(to: board), today: day, clock: p.clock)
            try draw(AppBoardView(presentation: after, focusDays: days, status: changed, actions: BoardActions()),
                     width: 2560, height: 1410, dark: false, file: "focus-after.png", into: directory)
        }

        for (name, width, height) in sizes {
            for dark in [false, true] {
                if dark && !["default", "min"].contains(name) { continue }
                let view = AppBoardView(presentation: p,
                                        status: BoardStatus(tasks: .synced(Date()), calendar: .ok),
                                        actions: BoardActions())
                try draw(view, width: width, height: height, dark: dark,
                         file: "window-\(name)\(dark ? "-dark" : "").png", into: directory)
            }
        }
    }

    private static func card(_ item: Item, _ p: FocusPresentation) -> some View {
        raised(TaskCard(item: item, presentation: p, dark: false) {})
    }

    private static func raised(_ content: some View) -> some View {
        content.boardScale(WindowLayout(width: 2560, height: 1410).scale)
            .background(RoundedRectangle(cornerRadius: 14).fill(.white)
                .shadow(color: .black.opacity(0.28), radius: 24, y: 8))
    }

    private static func draw(_ view: some View, width: CGFloat, height: CGFloat, dark: Bool,
                             file: String, into directory: URL) throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent(file))
        print("  \(file)  \(Int(width))x\(Int(height)) → drew \(Int(host.bounds.width))x\(Int(host.bounds.height))")
    }
}
