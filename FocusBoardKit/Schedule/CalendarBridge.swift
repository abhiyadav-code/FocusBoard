//
//  CalendarBridge.swift
//  FocusBoardKit
//
//  The seam between the planner and whatever calendar is attached, so planning
//  is testable without one and no view imports a calendar framework.
//

import Foundation

/// Whether the calendar can be reached, and why not when it cannot.
public enum CalendarAccess: Hashable, Sendable {
    case granted
    /// Never asked.
    case notDetermined
    /// Asked and refused, or refused by device policy.
    case denied
    /// Reachable in principle, broken in practice.
    case unavailable(reason: String)

    public var isUsable: Bool { self == .granted }

    public func message() -> String? {
        switch self {
        case .granted: return nil
        case .notDetermined: return "Open FocusBoard to allow calendar access"
        case .denied: return "Calendar access denied — check System Settings"
        case .unavailable(let reason): return reason
        }
    }
}

/// Reads busy time and writes blocks.
///
/// Deliberately small. Everything the app does with a calendar is: ask what is
/// taken, put something in, take it back out. Anything larger belongs on this
/// side of the seam, not behind it.
public protocol CalendarBridge: Sendable {

    var access: CalendarAccess { get async }

    /// Prompts for access if it has not been asked for.
    @discardableResult
    func requestAccess() async -> CalendarAccess

    /// Pulls the account before reading, and returns once the pull has been
    /// asked for rather than once it has finished.
    ///
    /// Calendar.app's copy of an Exchange account lags: invitations land late,
    /// and a day read mid-sync comes back emptier than it is. Every write goes
    /// through here first, because the cost of a stale read is a focus block
    /// sitting on top of a meeting.
    func refresh() async

    /// What is already taken on a day.
    ///
    /// Implementations must not return event titles; `BusyInterval` has no room
    /// for one on purpose, so a calendar read never brings meeting subjects into
    /// this process.
    func busy(on day: CalendarDate) async throws -> [BusyInterval]

    /// Writes a block and returns the calendar's own id for it.
    func create(block: TimeBlock, title: String, notes: String?) async throws -> String

    /// Removes a block previously written by `create`.
    func remove(externalId: String) async throws
}

/// A bridge that reports nothing and writes nowhere.
///
/// What the app falls back to when no route
/// is configured. It returns `.unavailable` rather than `.denied` so the reason
/// reaches the window instead of a misleading "access denied".
public struct UnattachedCalendar: CalendarBridge {

    public let reason: String

    public init(reason: String = "No calendar connected") {
        self.reason = reason
    }

    public var access: CalendarAccess {
        get async { .unavailable(reason: reason) }
    }

    @discardableResult
    public func requestAccess() async -> CalendarAccess {
        .unavailable(reason: reason)
    }

    public func refresh() async {}

    public func busy(on day: CalendarDate) async throws -> [BusyInterval] { [] }

    public func create(block: TimeBlock, title: String, notes: String?) async throws -> String {
        throw CalendarBridgeError.notAttached(reason)
    }

    public func remove(externalId: String) async throws {
        throw CalendarBridgeError.notAttached(reason)
    }
}

public enum CalendarBridgeError: Error, LocalizedError, Equatable {
    case notAttached(String)
    case accessDenied
    case noWritableCalendar
    case eventNotFound(String)
    case backendFailure(String)
    /// The slot was free when it was proposed and is not any more.
    ///
    /// The whole reason this case exists: Calendar.app's copy of an Exchange
    /// account arrives late, so a slot can be taken between the proposal and
    /// the write. Failing here is right — the alternative is a focus block
    /// double-booked over a meeting that was always there and had not arrived
    /// yet.
    case slotNoLongerFree(ClockRange)

    public var errorDescription: String? {
        switch self {
        case .notAttached(let reason): return reason
        case .accessDenied: return "Calendar access was refused."
        case .noWritableCalendar: return "No calendar on this account accepts new events."
        case .eventNotFound(let id): return "The calendar has no event \(id) any more."
        case .backendFailure(let message): return message
        case .slotNoLongerFree(let range):
            return "\(range.label) was taken by something that synced in after it was proposed."
        }
    }
}
