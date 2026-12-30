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
        ("third", 854, 1100), ("default", 1120, 720), ("half", 1280, 900), ("full", 2400, 1300),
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
        let board = Board(workstreams: sample.workstreams, items: sample.items, spans: sample.spans,
                          blackouts: sample.blackouts, schedule: schedule)
        let p = FocusPresentation(board: board, today: day, clock: ClockTime(hour: 12, minute: 20))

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
        for (name, width, height) in sizes {
            for dark in [false, true] {
                if dark && !["default", "min"].contains(name) { continue }
                let view = AppBoardView(presentation: p,
                                        status: BoardStatus(tasks: .synced(Date()), calendar: .ok),
                                        actions: BoardActions())
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let host = NSHostingView(rootView: view)
                window.contentView = host
                host.frame = NSRect(x: 0, y: 0, width: width, height: height)
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                let file = "window-\(name)\(dark ? "-dark" : "").png"
                try rep.representation(using: .png, properties: [:])?
                    .write(to: directory.appendingPathComponent(file))
                print("  \(file)  \(Int(width))x\(Int(height)) → drew \(Int(host.bounds.width))x\(Int(host.bounds.height))")
            }
        }
    }
}
