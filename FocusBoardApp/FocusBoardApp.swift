//
//  FocusBoardApp.swift
//  FocusBoardApp
//
//  One resizable window with today's focus, priorities and schedule next to five
//  weeks of Google Tasks, and a Settings window for the calendars.
//

import SwiftUI
import FocusBoardKit
import FocusBoardViews

@main
struct FocusBoardApp: App {

    @StateObject private var model = BoardModel()

    init() {
        // Command-line requests print and exit before any window
        // appears. Blocking here on purpose: the diagnostics exist to be run
        // from a shell against the installed bundle, and a GUI that opens first
        // would scroll the answer away behind a window.
        // Detached, not `Task {}`: `init()` runs on the main actor, so a
        // main-actor-isolated task cannot start while this thread is parked on
        // the semaphore, and the two wait on each other forever.
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            await Diagnostics.runIfRequested()
            semaphore.signal()
        }
        semaphore.wait()
    }

    var body: some SwiftUI.Scene {
        Window("FocusBoard", id: "board") {
            BoardWindow(model: model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 720)
        .windowResizability(.contentMinSize)

        // Adds Settings… (⌘,) to the FocusBoard menu.
        Settings {
            CalendarSettings(
                calendars: model.calendars,
                allowed: model.status.calendar != .notAllowed,
                allow: { Task { await model.allowCalendar() } },
                set: { id, shown in Task { await model.setCalendar(id, shown: shown) } })
        }
    }
}

private struct BoardWindow: View {

    @ObservedObject var model: BoardModel

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            AppBoardView(
                presentation: FocusPresentation(
                    board: model.board,
                    today: CalendarDate(date: timeline.date, calendar: .current),
                    clock: FocusPresentation.clock(of: timeline.date)),
                scheduleDay: model.scheduleDay,
                focusDays: model.focusDays,
                status: model.status,
                actions: BoardActions(
                    open: { NSWorkspace.shared.open($0) },
                    connect: { Task { await model.connect() } },
                    refresh: { Task { await model.refresh() } },
                    allowCalendar: { Task { await model.allowCalendar() } },
                    showDay: { day in Task { await model.showDay(day) } },
                    change: { item, change in Task { await model.change(item, change) } },
                    notice: { Task { await model.followNotice() } },
                    editFocus: { days, message in Task { await model.editFocus(days, message) } }))
        }
        .ignoresSafeArea()
        .task {
            await model.start()
            try? await Task.sleep(for: .seconds(1))
            Diagnostics.selfPortraitIfRequested()
        }
    }
}
