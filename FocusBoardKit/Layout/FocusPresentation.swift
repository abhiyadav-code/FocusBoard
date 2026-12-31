//
//  FocusPresentation.swift
//  FocusBoardKit
//
//  Everything the window shows, computed once from a board and a date.
//
//  The grid rolls instead of following the month: on the 29th, a month grid is
//  90% past days. It starts on the current week's first day and holds five weeks.
//

import Foundation

// MARK: - Dots

/// How a task reads as a dot in a cell too small for its title.
public enum DotStyle: Sendable, Hashable {
    case filled
    /// Past due.
    case ring
    /// In the plan, not yet in Google Tasks.
    case hairline
    /// Recently completed.
    case check
}

public struct DotModel: Sendable, Hashable, Identifiable {
    public let itemId: String
    public let hex: String
    public let style: DotStyle
    public var id: String { itemId }
}

// MARK: - Cells

public struct FocusCellModel: Sendable, Hashable, Identifiable {
    public let date: CalendarDate
    public let isToday: Bool
    public let isPast: Bool
    public let isWeekend: Bool
    public let isBlackout: Bool
    /// "JAN" on the first of a month, so the rolling grid stays orientable.
    public let monthLabel: String?
    /// The day's theme colour, nil on weekends and unthemed days.
    public let focusHex: String?
    /// The deliverable the day is for, for the wide cells that have room to say it.
    public let themeLabel: String?
    public let dots: [DotModel]
    public let overflowCount: Int
    public let milestoneHex: String?
    /// Items due that day, for tap targets.
    public let items: [Item]

    public var id: Int { date.dayNumber }
}

/// The "next milestone" countdown under the grid.
public struct MilestoneCountdown: Sendable, Hashable {
    public let span: Span
    public let hex: String
    public let date: CalendarDate
    public let daysLeft: Int
    public let openSteps: Int
}

// MARK: - Presentation

public struct FocusPresentation: Sendable {

    public static let weekCount = 5
    /// Completed items linger briefly, measured from the due date.
    public static let completedVisibleDays = 2

    public let index: BoardIndex
    public let today: CalendarDate
    /// Wall-clock time of the entry, for the schedule pane's "now" line.
    public let clock: ClockTime

    public let firstDay: CalendarDate
    public let cells: [FocusCellModel]
    public let weekdaySymbols: [String]

    public let focusPlan: FocusPlan
    public let todayFocus: DayFocus?
    public let focusWorkstream: Workstream?
    public let focusHex: String
    public let focusSpanLabel: String?

    /// The day's priorities: what gates the focus first, then what is slipping.
    public let top3: [Item]
    public let todaySchedule: [ScheduleEntry]
    public let allDayToday: [ScheduleEntry]

    public let overdueCount: Int
    /// "26 overdue · 3 due Wed · reviewers out thru Jan 1"
    public let headerSummary: String
    public let dayKicker: String    // "MONDAY"
    public let dayTitle: String     // "December 29"

    public let legend: [Workstream]
    public let nextMilestone: MilestoneCountdown?

    public var board: Board { index.board }

    public init(board: Board,
                today: CalendarDate = .today(),
                clock: ClockTime? = nil,
                calendar: Calendar = .current) {

        let index = BoardIndex(board: board)
        self.index = index
        self.today = today
        self.clock = clock ?? FocusPresentation.clock(of: Date(), calendar: calendar)

        // MARK: Grid window (week start follows the Mac)

        let firstWeekday = calendar.firstWeekday
        let lead = ((today.weekday - firstWeekday) % 7 + 7) % 7
        let firstDay = today.adding(days: -lead)
        self.firstDay = firstDay
        let dayCount = FocusPresentation.weekCount * 7
        let days = (0..<dayCount).map { firstDay.adding(days: $0) }
        let range = firstDay...days[dayCount - 1]

        let symbols = calendar.veryShortWeekdaySymbols
        self.weekdaySymbols = symbols.count == 7
            ? (0..<7).map { symbols[(firstWeekday - 1 + $0) % 7] }
            : ["S", "M", "T", "W", "T", "F", "S"]

        // MARK: Focus

        let plan = FocusPlan.derive(index: index, range: range)
        self.focusPlan = plan
        let todayFocus = plan.focus(on: today)
        self.todayFocus = todayFocus
        let focusWorkstream = todayFocus.flatMap { index.workstream($0.workstreamId) }
        self.focusWorkstream = focusWorkstream
        self.focusHex = Palette.hex(for: focusWorkstream)
        self.focusSpanLabel = todayFocus.flatMap { index.span($0.spanId)?.label }

        // MARK: Cells

        let completedCutoff = today.adding(days: -FocusPresentation.completedVisibleDays)
        let dotLimit = 3

        self.cells = days.map { date in
            let isWeekend = date.weekday == 1 || date.weekday == 7
            let visible = index.items(on: date).filter { item in
                item.isOpen || (item.isDone && date >= completedCutoff)
            }
            let dots: [DotModel] = visible.prefix(dotLimit).map { item in
                let hex = Palette.hex(for: index.workstream(for: item))
                let style: DotStyle
                if item.isDone {
                    style = .check
                } else if item.isOverdue(asOf: today) {
                    style = .ring
                } else if item.source == Merge.SourceID.planFile {
                    style = .hairline
                } else {
                    style = .filled
                }
                return DotModel(itemId: item.id, hex: hex, style: style)
            }
            let milestone = visible.first { $0.kind == .milestone || $0.kind == .readout }
            // Weekends keep no theme: the wash means "this day is for X", and a
            // weekend claimed by default would draw a plan nobody made.
            let focus = plan.focus(on: date).flatMap { isWeekend && $0.reason != .chosen ? nil : $0 }

            return FocusCellModel(
                date: date,
                isToday: date == today,
                isPast: date < today,
                isWeekend: isWeekend,
                isBlackout: index.isBlackout(date),
                monthLabel: date.day == 1
                    ? FocusPresentation.shortMonth(date, calendar: calendar) : nil,
                focusHex: focus.map { Palette.hex(for: index.workstream($0.workstreamId)) },
                themeLabel: focus.flatMap { index.span($0.spanId)?.label },
                dots: dots,
                overflowCount: max(0, visible.count - dots.count),
                milestoneHex: milestone.map { Palette.hex(for: index.workstream(for: $0)) },
                items: visible
            )
        }

        // MARK: Top 3
        //
        // What the day is actually for, in priority order: the focus
        // workstream's imminent work (due within three days), then what of its
        // work is already slipping (most recently missed first, because that is
        // the recoverable one), then its further-out work, then anything else on
        // the board. Never more than three — the point is a glance, not a list.

        let openItems = board.items.filter(\.isOpen)
        var picked: [Item] = []
        func add(_ candidates: [Item]) {
            for item in candidates where picked.count < 3 {
                if !picked.contains(where: { $0.id == item.id }) {
                    picked.append(item)
                }
            }
        }
        if let wsId = todayFocus?.workstreamId {
            let mine = openItems.filter { $0.workstreamId == wsId }
            let horizon = today.adding(days: 3)
            add(mine.filter { item in
                guard let due = item.due else { return false }
                return due >= today && due <= horizon
            }.sorted(by: FocusPresentation.dueThenTitle))
            add(mine.filter { $0.isOverdue(asOf: today) }
                .sorted { ($0.due ?? today) > ($1.due ?? today) })
            add(mine.filter { item in
                guard let due = item.due else { return false }
                return due > horizon
            }.sorted(by: FocusPresentation.dueThenTitle))
        }
        add(index.openDatedItems())
        self.top3 = picked

        // MARK: Schedule

        self.todaySchedule = FocusPresentation.timed(board.schedule, on: today)
        self.allDayToday = board.schedule.filter { $0.date == today && $0.isAllDay }

        // MARK: Header

        self.overdueCount = openItems.filter { $0.isOverdue(asOf: today) }.count
        var parts: [String] = []
        if overdueCount > 0 { parts.append("\(overdueCount) overdue") }
        if let nextDue = openItems.compactMap(\.due).filter({ $0 >= today }).min() {
            let count = openItems.filter { $0.due == nextDue }.count
            parts.append("\(count) due \(FocusPresentation.relativeLabel(nextDue, today: today, calendar: calendar))")
        }
        if let blackout = index.blackout(on: today) {
            parts.append("reviewers out thru \(FocusPresentation.absoluteLabel(blackout.end, calendar: calendar))")
        }
        self.headerSummary = parts.joined(separator: " · ")

        let anchor = today.date(in: calendar)
        self.dayKicker = FocusPresentation.format("EEEE", anchor, calendar)
            .uppercased(with: .current)
        self.dayTitle = FocusPresentation.format("MMMM d", anchor, calendar)

        // MARK: Legend and countdown

        // Areas in use, then any added in FocusBoard that nothing uses yet.
        let visible = index.visibleWorkstreams(in: range)
        let shown = Set(visible.map(\.id))
        self.legend = visible + board.workstreams.filter { $0.id.hasPrefix("mine:") && !shown.contains($0.id) }

        self.nextMilestone = board.spans
            // Today's focus is at the top already, so days given out one by one
            // count down to the next one's start.
            .map { (span: $0, date: $0.isFixed ? $0.start : index.milestoneDate(of: $0)) }
            .filter { $0.span.isFixed ? $0.date > today : $0.date >= today }
            .compactMap { entry -> MilestoneCountdown? in
                var open = index.steps(of: entry.span).filter(\.isOpen).count
                if let milestone = index.milestone(of: entry.span), milestone.isOpen { open += 1 }
                guard open > 0 || entry.span.isFixed else { return nil }
                return MilestoneCountdown(
                    span: entry.span,
                    hex: Palette.hex(for: index.workstream(for: entry.span)),
                    date: entry.date,
                    daysLeft: today.days(to: entry.date),
                    openSteps: open
                )
            }
            .min { a, b in
                if a.date != b.date { return a.date < b.date }
                return a.span.id < b.span.id
            }
    }

    // MARK: - Lookups

    /// The focus a day shows, which on a weekend is only one given to it.
    public func focus(on day: CalendarDate) -> Span? {
        guard let focus = focusPlan.focus(on: day), !day.isWeekend || focus.reason == .chosen else { return nil }
        return index.span(focus.spanId)
    }

    /// The days in view that show this focus, in order.
    public func days(showing focus: String) -> [CalendarDate] {
        cells.map(\.date).filter { self.focus(on: $0)?.id == focus }
    }

    /// Focuses still ahead, for giving a day to one of them.
    public var currentFocuses: [Span] {
        board.spans.filter { $0.end >= today }.sorted { ($0.start, $0.label) < ($1.start, $1.label) }
    }

    /// Any day's timed events, in order. The schedule can show days other than today.
    public func schedule(on day: CalendarDate) -> [ScheduleEntry] {
        FocusPresentation.timed(board.schedule, on: day)
    }

    public func allDay(on day: CalendarDate) -> [ScheduleEntry] {
        board.schedule.filter { $0.date == day && $0.isAllDay }
    }

    private static func timed(_ schedule: [ScheduleEntry], on day: CalendarDate) -> [ScheduleEntry] {
        schedule.filter { $0.date == day && !$0.isAllDay && !$0.range.isEmpty }
            .sorted { a, b in
                if a.range.start != b.range.start { return a.range.start < b.range.start }
                return a.id < b.id
            }
    }

    public func cells(inWeek row: Int) -> [FocusCellModel] {
        let start = row * 7
        guard start >= 0, start + 7 <= cells.count else { return [] }
        return Array(cells[start..<(start + 7)])
    }

    /// Where a tap on a schedule row lands: the entry's own link, else its
    /// task, else nothing.
    public func linkURL(for entry: ScheduleEntry) -> URL? {
        if let url = entry.linkURL { return url }
        if let itemId = entry.itemId, let item = index.item(itemId) { return item.linkURL }
        return nil
    }

    public func hex(for entry: ScheduleEntry) -> String {
        if let wsId = entry.workstreamId { return Palette.hex(for: index.workstream(wsId)) }
        if let itemId = entry.itemId, let item = index.item(itemId) {
            return Palette.hex(for: index.workstream(for: item))
        }
        return Palette.fallbackHex
    }

    // MARK: - Labels

    public func relativeDueLabel(_ due: CalendarDate?, calendar: Calendar = .current) -> String {
        FocusPresentation.relativeLabel(due, today: today, calendar: calendar)
    }

    public func absoluteDueLabel(_ date: CalendarDate?, calendar: Calendar = .current) -> String {
        FocusPresentation.absoluteLabel(date, calendar: calendar)
    }

    /// "Mon", "Jan 8", "3d late".
    static func relativeLabel(_ due: CalendarDate?, today: CalendarDate, calendar: Calendar) -> String {
        guard let due else { return "—" }
        let delta = today.days(to: due)
        if delta < 0 { return "\(-delta)d late" }
        if delta == 0 { return "Today" }
        if delta < 7 { return format("EEE", due.date(in: calendar), calendar) }
        return format("MMM d", due.date(in: calendar), calendar)
    }

    static func absoluteLabel(_ date: CalendarDate?, calendar: Calendar) -> String {
        guard let date else { return "—" }
        return format("MMM d", date.date(in: calendar), calendar)
    }

    static func shortMonth(_ date: CalendarDate, calendar: Calendar) -> String {
        format("MMM", date.date(in: calendar), calendar).uppercased(with: .current)
    }

    static func format(_ template: String, _ date: Date, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = .current
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: date)
    }

    public static func clock(of date: Date, calendar: Calendar = .current) -> ClockTime {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return ClockTime(hour: c.hour ?? 0, minute: c.minute ?? 0)
    }

    static func dueThenTitle(_ a: Item, _ b: Item) -> Bool {
        switch (a.due, b.due) {
        case let (x?, y?): return x != y ? x < y : a.title < b.title
        case (nil, _?): return false
        case (_?, nil): return true
        case (nil, nil): return a.title < b.title
        }
    }
}
