//
//  BoardModel.swift
//  FocusBoardApp
//
//  Keeps the window's board current: Google Tasks every minute and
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

    /// The focus of each day, as shown.
    @Published private(set) var focusDays = FocusDays()
    /// The same, as last seen in Google Tasks.
    private var savedDays = FocusDays()

    private let auth = GoogleAuth()
    private let calendar = EventKitCalendar()
    private var plan = Board.empty
    private var snapshot: GoogleTasksSnapshot?
    private var schedule: [ScheduleEntry] = []
    private var isSyncing = false
    private var started = false
    private var lastSync = Date.distantPast
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    /// One request a list, far below Google's daily allowance.
    private static let syncInterval: TimeInterval = 60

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
        snapshot.map(adoptFocusDays)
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
        // macOS slows the timers of an app whose window is covered, which is
        // when a board falls behind unnoticed. The Mac itself may still sleep.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Keeping tasks up to date")
        let timer = Timer(timeInterval: Self.syncInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        // `.common`, so an open menu or a drag does not hold it up.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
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
        case focus(FocusDays)
    }
    private var followUp: FollowUp?
    private var noticeTimer: Task<Void, Never>?
    /// Changes made here, kept until a sync that started after them.
    private var localChanges: [(task: String, change: TaskChange, at: Date)] = []

    func change(_ item: Item, _ change: TaskChange) async {
        guard let id = item.googleTaskId, let list = snapshot?.listId(ofTask: id) else {
            return await tell("Nothing was changed", "“\(item.title)” is no longer in Google Tasks. Refresh and try again.")
        }
        // Asking first beats a refusal afterwards: a click that looks as if it
        // worked and did not is the worst outcome.
        if !mayChange {
            let then: String
            switch change {
            case .completed: then = "“\(item.title)” is marked as done"
            case .due(let day): then = "“\(item.title)” moves to \(day.map(Self.name) ?? "no date")"
            }
            guard await askPermission(then) else { return }
        }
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
                let when = day.map(Self.name) ?? "no date"
                show("Moved to \(when): \(item.title)", action: "Undo", then: .undo(item, .due(item.due), list: list))
            }
            apply(change, task: id)
        } catch GoogleTasksClient.Failure.needsPermission {
            mayChange = false
            await tell("Nothing was changed", "Google didn't give FocusBoard permission to change tasks. "
                + "Try again, and tick the box for Google Tasks if Google shows one.")
        } catch {
            await tell("Nothing was changed", error.localizedDescription)
        }
    }

    /// Signs in again for permission to change tasks. True once it is given.
    private func askPermission(_ then: String) async -> Bool {
        guard await ask("Allow FocusBoard to change your tasks?",
                        "So far it can only read them. Google asks for your OK in the browser, once. "
                            + "After that, \(then).",
                        confirm: "Continue in Browser") else { return false }
        await connect(for: .change)
        if mayChange { return true }
        var reason = "Google's permission page wasn't finished."
        if case .failed(let text, _) = status.tasks { reason = text }
        await tell("Nothing was changed", reason)
        // The earlier sign-in still works for reading.
        await syncTasks()
        return false
    }

    private static func name(_ day: CalendarDate) -> String {
        day.date().formatted(.dateTime.weekday().month().day())
    }

    /// A dialog on the window. True for the confirming button.
    private func ask(_ title: String, _ text: String, confirm: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: "Not Now")
        return await run(alert) == .alertFirstButtonReturn
    }

    private func tell(_ title: String, _ text: String) async {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        _ = await run(alert)
    }

    private func run(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        // The task's card is closing as this opens.
        try? await Task.sleep(for: .seconds(0.3))
        NSApplication.shared.activate(ignoringOtherApps: true)
        let window = NSApplication.shared.windows.first { $0.isVisible && $0.canBecomeMain && $0.attachedSheet == nil }
        guard let window else { return alert.runModal() }
        return await alert.beginSheetModal(for: window)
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
            await tell("Couldn't undo", error.localizedDescription)
        }
    }

    /// The button in the notice.
    func followNotice() async {
        guard let next = followUp else { return }
        clearNotice()
        switch next {
        case .undo(let item, let change, let list): await undo(item, change, list: list)
        case .focus(let before): await store(before)
        }
    }

    private func apply(_ change: TaskChange, task id: String) {
        guard let changed = snapshot?.applying(change, toTask: id) else { return }
        snapshot = changed
        try? Self.save(changed)
        compose()
    }

    private func show(_ text: String, action: String? = nil, then next: FollowUp? = nil, seconds: Double = 10) {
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

    // MARK: Focus days

    private var isWritingFocus = false
    private var lastFocusWrite = Date.distantPast

    private func adoptFocusDays(_ snapshot: GoogleTasksSnapshot) {
        savedDays = FocusDays(snapshot)
        focusDays = savedDays
    }

    /// Keeps your change to the focus days, with a way back.
    func editFocus(_ days: FocusDays, _ message: String) async {
        let before = focusDays
        guard days != before else { return }
        if savedDays.listId == nil {
            // Another computer may have started the list since the last sync.
            await syncTasks()
            guard savedDays.listId == nil else {
                return await tell("Your focus days just arrived from Google Tasks", "Nothing was changed. Have a look and try again.")
            }
        }
        if !mayChange {
            guard await askPermission("your focus days are kept in a list called “\(FocusDays.listTitle)” in Google Tasks, "
                + "where your other computers and your assistant can see them") else { return }
        }
        show(message, action: "Undo", then: .focus(before.isInUse ? before : FocusDays(startingFrom: presentation)))
        await store(days)
    }

    private var presentation: FocusPresentation { FocusPresentation(board: board) }

    /// Shows the change at once and writes it to Google Tasks behind it. A change
    /// made while another is being written waits its turn in `focusDays`.
    private func store(_ days: FocusDays) async {
        focusDays = days
        compose()
        guard !isWritingFocus else { return }
        isWritingFocus = true
        do {
            let client = GoogleTasksClient(auth: auth)
            if savedDays.listId == nil { savedDays.adopt(list: try await client.focusList()) }
            let list = savedDays.listId!
            while true {
                focusDays.adopt(placeOf: savedDays)
                let target = focusDays
                let writes = target.writes(from: savedDays)
                if writes.isEmpty { break }
                var written = target
                for write in writes {
                    guard let id = try await client.apply(write, focusList: list),
                          case .add(let key, _, _, _) = write else { continue }
                    written.adopt(id, for: key)
                    focusDays.adopt(id, for: key)
                }
                savedDays = written
            }
            isWritingFocus = false
            lastFocusWrite = Date()
        } catch {
            isWritingFocus = false
            lastFocusWrite = Date()
            clearNotice()
            if case GoogleTasksClient.Failure.needsPermission = error { mayChange = false }
            // Google Tasks has the truth; what did not get there is taken back.
            focusDays = savedDays
            compose()
            await syncTasks()
            await tell("Your focus change wasn't saved", error.localizedDescription)
        }
    }

    // MARK: Google

    /// Set once permission to change tasks was given, so that connecting again
    /// does not quietly go back to reading only.
    private var mayChange: Bool {
        get { UserDefaults.standard.bool(forKey: "mayChangeTasks") }
        set { UserDefaults.standard.set(newValue, forKey: "mayChangeTasks") }
    }

    func connect(for asked: GoogleAuth.Permission? = nil) async {
        let permission = asked ?? (mayChange ? .change : .read)
        status.tasks = .signingIn
        do {
            try await auth.signIn(for: permission)
            if permission == .change { mayChange = true }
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
            if !isWritingFocus, lastFocusWrite < began { adoptFocusDays(fresh) }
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
            board = focusDays.applied(to: LiveBoard.compose(snapshot: snapshot, plan: plan, schedule: schedule))
        } else {
            board = Board(schedule: schedule)
        }
    }
}
