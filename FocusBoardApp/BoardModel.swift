//
//  BoardModel.swift
//  FocusBoardApp
//
//  Keeps the window's board current: Google Tasks every five minutes and
//  whenever the app comes forward, the calendar the moment it changes.
//

import AppKit
import EventKit
import SwiftUI
import FocusBoardKit
import FocusBoardViews

@MainActor
final class BoardModel: ObservableObject {

    @Published private(set) var board: Board = .empty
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
            Task { @MainActor in await self?.loadCalendar() }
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
        if Date().timeIntervalSince(lastSync) > 60 { await syncTasks() }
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

    func connect() async {
        status.tasks = .signingIn
        do {
            try await auth.signIn()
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
            let fresh = try await GoogleTasksClient(auth: auth).snapshot()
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
