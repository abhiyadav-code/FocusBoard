//
//  BoardModel.swift
//  FocusBoardApp
//
//  Keeps the window's board current: Google Tasks every five minutes and
//  whenever the app comes forward, the calendar the moment it changes. Ticks
//  tasks off and moves their dates in Google Tasks.
//

import AppKit
import EventKit
import SwiftUI
import FocusBoardKit
import FocusBoardViews

@MainActor
final class BoardModel: ObservableObject {

    @Published private(set) var board: Board = .empty
    /// The day in the left column. Nil follows today.
    @Published private(set) var scheduleDay: CalendarDate?
    @Published private(set) var calendars: [CalendarChoice] = []
    @Published private(set) var status = BoardStatus(tasks: .syncing(last: nil), calendar: .ok)

    private let auth = GoogleAuth()
    private let calendar = EventKitCalendar()
    private var plan = Board.empty
    private var snapshot: GoogleTasksSnapshot?
    private var schedule: [ScheduleEntry] = []
    private var isSyncing = false
    private var started = false
    private var lastSync = Date.distantPast
    private var timer: Timer?

    nonisolated static var cacheURL: URL {
        BoardStore.containerURL.appendingPathComponent("google-tasks.json")
    }

    // MARK: Lifecycle

    func start() async {
        guard !started else { return }
        started = true
        snapshot = (try? Data(contentsOf: Self.cacheURL))
            .flatMap { try? JSONDecoder().decode(GoogleTasksSnapshot.self, from: $0) }
        loadPlan()
        compose()

        let center = NotificationCenter.default
        center.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.loadCalendar() }
        }
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refreshIfOld() }
        }
        center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleDay = nil
                await self?.loadCalendar()
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }

        if case .notDetermined = await calendar.access { await calendar.requestAccess() }
        await loadCalendar()
        await syncTasks()
    }

    func refresh() async {
        loadPlan()
        await loadCalendar()
        await syncTasks()
    }

    private func refreshIfOld() async {
        loadPlan()
        await loadCalendar()
        // Coming back from Google Tasks should show what was changed there. The
        // few seconds only absorb quick switching between windows.
        if Date().timeIntervalSince(lastSync) > 5 { await syncTasks() }
    }

    // MARK: Sources

    /// Read again on every refresh, so an edited plan shows without a restart.
    /// A plan that is missing or does not parse leaves the last good one.
    private func loadPlan() {
        if let fresh = BoardStore.load(from: BoardStore.planURL) { plan = fresh }
    }

    func allowCalendar() async {
        if case .granted = await calendar.requestAccess() {
            await loadCalendar()
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    private func loadCalendar() async {
        guard case .granted = await calendar.access else {
            status.calendar = .notAllowed
            return
        }
        calendars = CalendarChoice.applying(
            saved: UserDefaults.standard.stringArray(forKey: Self.shownCalendarsKey),
            to: calendar.choices())
        let shown = Set(calendars.filter(\.isShown).map(\.id))
        schedule = calendar.schedule(on: .today(), calendarIds: shown)
        if let day = scheduleDay, day != .today() {
            schedule += calendar.schedule(on: day, calendarIds: shown)
        }
        status.calendar = shown.isEmpty ? .noneShown : .ok
        compose()
    }

    private static let shownCalendarsKey = "shownCalendars"

    func setCalendar(_ id: String, shown: Bool) async {
        var ids = Set(calendars.filter(\.isShown).map(\.id))
        if shown { ids.insert(id) } else { ids.remove(id) }
        UserDefaults.standard.set(ids.sorted(), forKey: Self.shownCalendarsKey)
        await loadCalendar()
    }

    func showDay(_ day: CalendarDate) async {
        scheduleDay = day == .today() ? nil : day
        await loadCalendar()
    }

    // MARK: Changing tasks

    private enum FollowUp {
        case undo(Item, TaskChange, list: String)
        case retry(Item, TaskChange)
    }
    private var followUp: FollowUp?
    private var noticeTimer: Task<Void, Never>?
    /// Changes made here, kept until a sync that started after them.
    private var localChanges: [(task: String, change: TaskChange, at: Date)] = []

    func change(_ item: Item, _ change: TaskChange) async {
        guard let id = item.googleTaskId, let list = snapshot?.listId(ofTask: id) else { return }
        if change == .completed(true) { status.done.insert(item.id) }
        defer { status.done.remove(item.id) }
        do {
            try await GoogleTasksClient(auth: auth).apply(change, task: id, list: list)
            localChanges.append((id, change, Date()))
            switch change {
            case .completed:
                show("Done: \(item.title)", action: "Undo", then: .undo(item, .completed(false), list: list))
                // Long enough to see the tick before the task leaves the board.
                try? await Task.sleep(for: .seconds(1.2))
                if localChanges.last(where: { $0.task == id })?.change == .completed(false) { return }
            case .due(let day):
                let when = day.map { $0.date().formatted(.dateTime.weekday().month().day()) } ?? "no date"
                show("Moved to \(when): \(item.title)", action: "Undo", then: .undo(item, .due(item.due), list: list))
            }
            apply(change, task: id)
        } catch GoogleTasksClient.Failure.needsPermission {
            show("To change tasks, FocusBoard needs your OK in Google.", action: "Allow",
                 then: .retry(item, change), seconds: 20)
        } catch {
            show("Google Tasks wasn't changed. \(error.localizedDescription)")
        }
    }

    private func undo(_ item: Item, _ change: TaskChange, list: String) async {
        guard let id = item.googleTaskId else { return }
        do {
            try await GoogleTasksClient(auth: auth).apply(change, task: id, list: list)
            localChanges.append((id, change, Date()))
            status.done.remove(item.id)
            if snapshot?.listId(ofTask: id) != nil {
                apply(change, task: id)
            } else {
                // A sync in between already dropped the finished task.
                await syncTasks()
            }
        } catch {
            show("Couldn't undo. \(error.localizedDescription)")
        }
    }

    /// The button in the notice.
    func followNotice() async {
        guard let next = followUp else { return }
        clearNotice()
        switch next {
        case .undo(let item, let change, let list): await undo(item, change, list: list)
        case .retry(let item, let change):
            await connect(for: .change)
            if case .synced = status.tasks { await self.change(item, change) }
        }
    }

    private func apply(_ change: TaskChange, task id: String) {
        guard let changed = snapshot?.applying(change, toTask: id) else { return }
        snapshot = changed
        try? Self.save(changed)
        compose()
    }

    private func show(_ text: String, action: String? = nil, then next: FollowUp? = nil, seconds: Double = 8) {
        noticeTimer?.cancel()
        followUp = next
        status.notice = .init(text, action: action)
        noticeTimer = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { clearNotice() }
        }
    }

    private func clearNotice() {
        noticeTimer?.cancel()
        followUp = nil
        status.notice = nil
    }

    // MARK: Google

    /// Set once permission to change tasks was given, so that connecting again
    /// does not quietly go back to reading only.
    private static let mayChangeKey = "mayChangeTasks"

    func connect(for asked: GoogleAuth.Permission? = nil) async {
        let permission = asked ?? (UserDefaults.standard.bool(forKey: Self.mayChangeKey) ? .change : .read)
        status.tasks = .signingIn
        do {
            try await auth.signIn(for: permission)
            if permission == .change { UserDefaults.standard.set(true, forKey: Self.mayChangeKey) }
            // `syncTasks` stands aside while a sign-in is open, so close it first.
            status.tasks = .syncing(last: snapshot?.fetchedAt)
            NSApplication.shared.activate(ignoringOtherApps: true)
            await syncTasks()
        } catch {
            status.tasks = .failed(error.localizedDescription, last: snapshot?.fetchedAt)
        }
    }

    private func syncTasks() async {
        guard !isSyncing, status.tasks != .signingIn else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            switch try await auth.state() {
            case .needsSetup: status.tasks = .needsSetup; return
            case .needsSignIn: status.tasks = .needsSignIn; return
            case .ready: break
            }
            status.tasks = .syncing(last: snapshot?.fetchedAt)
            let began = Date()
            var fresh = try await GoogleTasksClient(auth: auth).snapshot()
            localChanges.removeAll { $0.at < began }
            for change in localChanges { fresh = fresh.applying(change.change, toTask: change.task) }
            snapshot = fresh
            lastSync = Date()
            try? Self.save(fresh)
            compose()
            status.tasks = .synced(fresh.fetchedAt)
        } catch GoogleAuthError.notSignedIn {
            status.tasks = .needsSignIn
        } catch {
            status.tasks = .failed(error.localizedDescription, last: snapshot?.fetchedAt)
        }
    }

    nonisolated static func save(_ snapshot: GoogleTasksSnapshot) throws {
        try BoardStore.write(JSONEncoder().encode(snapshot), to: cacheURL)
    }

    /// Without a snapshot the board holds only the calendar. It never falls back
    /// to sample tasks: a board that looks real and is not is worse than empty.
    private func compose() {
        if let snapshot {
            board = LiveBoard.compose(snapshot: snapshot, plan: plan, schedule: schedule)
        } else {
            board = Board(schedule: schedule)
        }
    }
}
