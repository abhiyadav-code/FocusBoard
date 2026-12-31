//
//  DayFocus.swift
//  FocusBoardKit
//
//  One theme per day.
//
//  Nobody does strategy, design, research and operations work on the same day, so
//  a calendar that shows five colours on one day describes an impossibility. The
//  useful question is not "what is due" but "what is today for", and the answer
//  is one deliverable.
//

public struct DayFocus: Sendable, Hashable {

    /// Why this workstream was proposed for this day.
    public enum Reason: String, Sendable, Hashable {
        /// The deliverable's milestone falls on this very day.
        case milestoneToday
        /// The nearest milestone still ahead belongs to this deliverable.
        case nearestDeadline
        /// Every milestone covering this day has already passed; the one that
        /// passed most recently still owns it, because it is the thing running
        /// late.
        case overdue
        /// The day was given to it.
        case chosen
    }

    public let date: CalendarDate
    public let workstreamId: String
    public let spanId: String
    public let milestoneDate: CalendarDate
    public let reason: Reason
    /// How many days from this day to the milestone. Negative when it has passed.
    public let daysToMilestone: Int
    /// Open items on this span, which is the work the day is actually for.
    public let openStepCount: Int

    public init(date: CalendarDate,
                workstreamId: String,
                spanId: String,
                milestoneDate: CalendarDate,
                reason: Reason,
                daysToMilestone: Int,
                openStepCount: Int) {
        self.date = date
        self.workstreamId = workstreamId
        self.spanId = spanId
        self.milestoneDate = milestoneDate
        self.reason = reason
        self.daysToMilestone = daysToMilestone
        self.openStepCount = openStepCount
    }
}

/// A focus proposal for every day in a window.
public struct FocusPlan: Sendable {

    private let byDate: [CalendarDate: DayFocus]

    public init(byDate: [CalendarDate: DayFocus]) {
        self.byDate = byDate
    }

    public func focus(on date: CalendarDate) -> DayFocus? { byDate[date] }

    public var isEmpty: Bool { byDate.isEmpty }
    public var count: Int { byDate.count }

    /// Days carrying this workstream, in order. Used to answer "when is the next
    /// strategy day".
    public func days(forWorkstream id: String) -> [CalendarDate] {
        byDate.values.filter { $0.workstreamId == id }.map(\.date).sorted()
    }

    /// The next day on or after `date` whose focus is `id`, which is where a
    /// missed task would be picked back up.
    public func nextDay(forWorkstream id: String, onOrAfter date: CalendarDate) -> CalendarDate? {
        days(forWorkstream: id).first { $0 >= date }
    }

    // MARK: Derivation

    /// Proposes a focus for every day in `range`.
    ///
    /// The rule, in one sentence: a day belongs to the deliverable whose
    /// milestone is the soonest one still ahead of it, among the deliverables
    /// whose span covers that day and that still have open work.
    ///
    /// Deliberate consequences:
    ///
    /// - Consecutive days cluster. A span running 28–31 December with a
    ///   milestone on the 31st owns all four days until something nearer
    ///   appears, which is what "launch week" means.
    /// - A milestone that has passed stops claiming later days, unless nothing
    ///   else covers them — then the latest-passed one keeps the day, because a
    ///   late deliverable is still the thing to work on.
    /// - A day a span covers but has no open work on is not claimed by it. The
    ///   point is where to spend the day, and finished work needs none.
    /// - Blackout days are claimed like any other. A blackout means reviewers
    ///   are out, not that nobody is working.
    /// - A day that was given a focus keeps it, whatever the rule says.
    /// - Ties break on more open work first, then on span id, so the plan is
    ///   stable across renders.
    public static func derive(index: BoardIndex,
                              range: ClosedRange<CalendarDate>) -> FocusPlan {

        let candidates: [(span: Span, milestone: CalendarDate, openSteps: Int)] =
            index.spans(overlapping: range).compactMap { span in
                var open = index.steps(of: span).filter(\.isOpen).count
                if let milestone = index.milestone(of: span), milestone.isOpen { open += 1 }
                guard open > 0 else { return nil }
                return (span, index.milestoneDate(of: span), open)
            }
        let chosen = index.board.chosenDays
        guard !candidates.isEmpty || !chosen.isEmpty else { return FocusPlan(byDate: [:]) }

        var result: [CalendarDate: DayFocus] = [:]
        var day = range.lowerBound
        while day <= range.upperBound {
            defer { day = CalendarDate(dayNumber: day.dayNumber + 1) }

            if let choice = chosen[day] {
                guard let span = choice.flatMap(index.span) else { continue }
                let milestone = index.milestoneDate(of: span)
                result[day] = DayFocus(date: day, workstreamId: span.workstreamId, spanId: span.id,
                                       milestoneDate: milestone, reason: .chosen,
                                       daysToMilestone: day.days(to: milestone),
                                       openStepCount: index.steps(of: span).filter(\.isOpen).count)
                continue
            }

            let covering = candidates.filter { $0.span.start <= day && day <= $0.span.end }
            guard !covering.isEmpty else { continue }

            let ahead = covering.filter { $0.milestone >= day }
            let pool = ahead.isEmpty ? covering : ahead

            let winner = pool.min { a, b in
                // Ahead: soonest wins. Behind: the one that passed most
                // recently wins, which is the same comparison reversed.
                if a.milestone != b.milestone {
                    return ahead.isEmpty ? a.milestone > b.milestone : a.milestone < b.milestone
                }
                if a.openSteps != b.openSteps { return a.openSteps > b.openSteps }
                return a.span.id < b.span.id
            }
            guard let winner else { continue }

            let distance = winner.milestone.dayNumber - day.dayNumber
            let reason: DayFocus.Reason
            if distance == 0 {
                reason = .milestoneToday
            } else if distance > 0 {
                reason = .nearestDeadline
            } else {
                reason = .overdue
            }

            result[day] = DayFocus(date: day,
                                   workstreamId: winner.span.workstreamId,
                                   spanId: winner.span.id,
                                   milestoneDate: winner.milestone,
                                   reason: reason,
                                   daysToMilestone: distance,
                                   openStepCount: winner.openSteps)
        }
        return FocusPlan(byDate: result)
    }
}
