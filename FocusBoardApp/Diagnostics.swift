//
//  Diagnostics.swift
//  FocusBoardApp
//
//  Command-line requests, answered before any window opens:
//
//    --import-google-client   Google client JSON on standard input → keychain
//    --import-plan            plan JSON on standard input → plan.json
//    --import-tasks           task snapshot on standard input → the cache
//    --calendars              what EventKit can see
//    --propose                the next focus block the planner would pick; writes nothing
//    --self-portrait          the live window draws itself to window.png
//
//  The last three need the app's own calendar consent, so start them with
//  `open -a FocusBoard --args …`. Their answer is in diagnostics.txt or window.png
//  in the app's container.
//

import AppKit
import Foundation
import FocusBoardKit

enum Diagnostics {

    static var outputURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("diagnostics.txt")
    }

    private static var transcript: [String] = []

    private static func emit(_ line: String) {
        print(line)
        transcript.append(line)
    }

    private static func flush() {
        try? transcript.joined(separator: "\n")
            .appending("\n")
            .write(to: outputURL, atomically: true, encoding: .utf8)
    }

    /// Runs a diagnostic if the arguments ask for one, and never returns when
    /// it does.
    static func runIfRequested() async {
        let arguments = Set(CommandLine.arguments.dropFirst())
        guard !arguments.isEmpty else { return }

        if arguments.contains("--calendars") {
            await printCalendars()
            flush()
            exit(0)
        }
        // The imports read standard input, so no path has to cross the sandbox and
        // nothing secret appears in the process list.
        if arguments.contains("--import-google-client") {
            do {
                try GoogleAuth.store(client: GoogleClient(consoleJSON: FileHandle.standardInput.readDataToEndOfFile()))
                print("google client: stored in keychain")
                exit(0)
            } catch {
                print("google client: failed (\(error.localizedDescription))")
                exit(1)
            }
        }
        if arguments.contains("--import-plan") {
            do {
                let plan = try BoardStore.decode(FileHandle.standardInput.readDataToEndOfFile())
                try BoardStore.save(plan, to: BoardStore.planURL)
                print("plan: \(plan.spans.count) spans, \(plan.workstreams.count) workstreams stored")
                for warning in plan.validate() { print("  warning: \(warning.description)") }
                exit(0)
            } catch {
                print("plan: failed (\(error.localizedDescription))")
                exit(1)
            }
        }
        if arguments.contains("--import-tasks") {
            do {
                let snapshot = try JSONDecoder().decode(GoogleTasksSnapshot.self,
                                                        from: FileHandle.standardInput.readDataToEndOfFile())
                try await BoardModel.save(snapshot)
                print("tasks: \(snapshot.lists.map(\.tasks.count).reduce(0, +)) cached")
                exit(0)
            } catch {
                print("tasks: failed (\(error.localizedDescription))")
                exit(1)
            }
        }
        if arguments.contains("--propose") {
            await printProposal()
            flush()
            exit(0)
        }
    }

    /// `--self-portrait`: the live window draws itself to `window.png` in the
    /// app's own container, so a check needs no screen-recording permission.
    @MainActor
    static func selfPortraitIfRequested() {
        guard CommandLine.arguments.contains("--self-portrait"),
              let view = NSApplication.shared.windows.first(where: { $0.frame.width > 400 })?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("window.png"))
    }

    private static func printCalendars() async {
        let bridge = EventKitCalendar()
        let access = await bridge.access
        emit("access: \(describe(access))")
        guard access.isUsable else { return }

        let calendars = bridge.calendarSummary()
        emit("calendars: \(calendars.count)")
        for entry in calendars {
            emit("  \(entry.writable ? "rw" : "r-")  \(entry.title)  [\(entry.source)]")
        }
        let writable = calendars.filter(\.writable).count
        emit("writable: \(writable)")
        if writable == 0 {
            emit("note: nothing on this account accepts new events, so blocks cannot be written")
        }
    }

    private static func printProposal() async {
        let bridge = EventKitCalendar()
        guard await bridge.access.isUsable else {
            emit("access: not granted — run --calendars first")
            return
        }

        let today = CalendarDate.today()
        guard let plan = BoardStore.load(from: BoardStore.planURL) else {
            emit("plan: none. Import one with --import-plan")
            return
        }
        let presentation = FocusPresentation(board: plan, today: today)

        emit("today: \(today.iso)")

        // Busy time, as counts only. Event titles are not read into this
        // process at all — `BusyInterval` has no field for one.
        await bridge.refresh()
        let busy = (try? await bridge.busy(on: today)) ?? []
        let timed = busy.filter { !$0.isAllDay }
        emit("busy: \(timed.count) timed, \(busy.count - timed.count) all-day")
        for interval in timed.sorted(by: { $0.range.start < $1.range.start }) {
            emit("  \(interval.range.label)")
        }
        emit("free: " + (BlockPlanner.freeRanges(on: today, busy: busy)
            .map(\.label).joined(separator: ", ").ifEmpty("none in working hours")))

        guard let focus = presentation.todayFocus else {
            emit("focus: none for today")
            return
        }
        let span = presentation.index.span(focus.spanId)
        emit("focus: \(span?.label ?? focus.spanId) (due \(focus.milestoneDate.iso), "
              + "\(focus.daysToMilestone) days)")

        guard let span else { return }
        let milestone = presentation.index.milestone(of: span)
        let work = presentation.index.steps(of: span) + [milestone].compactMap { $0 }
        guard let item = work.filter(\.isOpen).min(by: { ($0.due ?? span.end) < ($1.due ?? span.end) }) else {
            emit("work: nothing open on this deliverable")
            return
        }
        emit("work: \(item.title)")

        let isMilestone = milestone?.id == item.id
        let duration = BlockPlanner.defaultDurationMinutes(isMilestone: isMilestone)
        let scheduler = BlockScheduler(bridge: bridge)
        do {
            let block = try await scheduler.propose(itemId: item.id,
                                                    spanId: focus.spanId,
                                                    on: today,
                                                    durationMinutes: duration)
            if let block {
                emit("proposal: \(block.range.label) (\(duration) min) — NOT written")
            } else {
                emit("proposal: no \(duration)-minute slot free today")
            }
        } catch {
            emit("proposal: failed — \(error.localizedDescription)")
        }
    }

    private static func describe(_ access: CalendarAccess) -> String {
        switch access {
        case .granted: return "granted"
        case .notDetermined: return "not asked"
        case .denied: return "denied"
        case .unavailable(let reason): return "unavailable (\(reason))"
        }
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
