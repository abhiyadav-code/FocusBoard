//
//  BoardIndex.swift
//  FocusBoardKit
//
//  Lookup tables over a `Board`, built in one pass so views do no searching.
//

import Foundation

public struct BoardIndex: Sendable {

    public let board: Board

    private let itemsById: [String: Item]
    private let spansById: [String: Span]
    private let workstreamsById: [String: Workstream]
    private let itemsByDueDate: [CalendarDate: [Item]]
    /// item id → every span that lists it in `stepItemIds`.
    private let spanIdsByGatedItem: [String: [String]]

    public init(board: Board) {
        self.board = board

        self.itemsById = Dictionary(board.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.spansById = Dictionary(board.spans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.workstreamsById = Dictionary(board.workstreams.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let order = Dictionary(board.workstreams.map { ($0.id, $0.order) }, uniquingKeysWith: { first, _ in first })
        var byDue: [CalendarDate: [Item]] = [:]
        for item in board.items {
            guard let due = item.due else { continue }
            byDue[due, default: []].append(item)
        }
        // Stable, meaningful order within a day: milestones first so a day that
        // carries one shows it, then workstream order, then title.
        for (day, items) in byDue {
            byDue[day] = items.sorted { a, b in
                let aMilestone = a.kind == .milestone || a.kind == .readout
                let bMilestone = b.kind == .milestone || b.kind == .readout
                if aMilestone != bMilestone { return aMilestone }
                let ao = order[a.workstreamId] ?? .max
                let bo = order[b.workstreamId] ?? .max
                if ao != bo { return ao < bo }
                return a.title < b.title
            }
        }
        self.itemsByDueDate = byDue

        // Many-to-many on purpose: one item can gate two deliverables while its
        // own `spanId` names only the first.
        var gated: [String: [String]] = [:]
        for span in board.spans {
            for itemId in span.stepItemIds where !(gated[itemId]?.contains(span.id) ?? false) {
                gated[itemId, default: []].append(span.id)
            }
            if let milestone = span.milestoneItemId, !(gated[milestone]?.contains(span.id) ?? false) {
                gated[milestone, default: []].append(span.id)
            }
        }
        self.spanIdsByGatedItem = gated
    }

    // MARK: - Lookups

    public func item(_ id: String) -> Item? { itemsById[id] }
    public func span(_ id: String) -> Span? { spansById[id] }
    public func workstream(_ id: String) -> Workstream? { workstreamsById[id] }

    public func workstream(for item: Item) -> Workstream? { workstreamsById[item.workstreamId] }
    public func workstream(for span: Span) -> Workstream? { workstreamsById[span.workstreamId] }

    /// Items due on `date`, already ordered for display.
    public func items(on date: CalendarDate) -> [Item] { itemsByDueDate[date] ?? [] }

    /// Every span this item is a step of, or the milestone of.
    ///
    /// An item may gate more than one deliverable; see the note in `init`.
    public func spanIds(gatedBy itemId: String) -> [String] { spanIdsByGatedItem[itemId] ?? [] }

    /// The steps of a span, resolved and ordered the way the plan file listed them.
    /// Ids that resolve to nothing are dropped rather than rendered as blanks.
    public func steps(of span: Span) -> [Item] {
        span.stepItemIds.compactMap { itemsById[$0] }
    }

    public func milestone(of span: Span) -> Item? {
        span.milestoneItemId.flatMap { itemsById[$0] }
    }

    /// The date a span's milestone lands on: the milestone item's due date when
    /// there is one, otherwise the span's own end. A focus with days of its own ends when they do.
    public func milestoneDate(of span: Span) -> CalendarDate {
        span.isFixed ? span.end : milestone(of: span)?.due ?? span.end
    }

    public func isBlackout(_ date: CalendarDate) -> Bool {
        board.blackouts.contains { $0.covers(date) }
    }

    public func blackout(on date: CalendarDate) -> Blackout? {
        board.blackouts.first { $0.covers(date) }
    }

    // MARK: - Derived collections

    /// Open items with a due date, soonest first. Overdue items come first of all.
    public func openDatedItems() -> [Item] {
        board.items
            .filter { $0.isOpen && $0.due != nil }
            .sorted { a, b in
                guard let ad = a.due, let bd = b.due else { return false }
                if ad != bd { return ad < bd }
                return a.title < b.title
            }
    }

    /// Open items with no due date.
    public func undatedOpenItems() -> [Item] {
        board.items.filter { $0.isOpen && $0.due == nil }
    }

    /// The single next thing, to do.
    ///
    /// "Next" means the soonest open item, and an overdue one is more next than
    /// anything upcoming.
    public func nextOpenItem(asOf today: CalendarDate) -> Item? {
        openDatedItems().first
    }

    /// Workstreams that have an item or a span touching `dates`, in board order.
    public func visibleWorkstreams(in dates: ClosedRange<CalendarDate>) -> [Workstream] {
        var ids = Set<String>()
        for item in board.items {
            if let due = item.due, dates.contains(due) { ids.insert(item.workstreamId) }
        }
        for span in board.spans where span.end >= dates.lowerBound && span.start <= dates.upperBound {
            ids.insert(span.workstreamId)
        }
        return board.workstreams
            .filter { ids.contains($0.id) }
            .sorted { ($0.order, $0.label) < ($1.order, $1.label) }
    }

    /// Spans overlapping `dates`, in a stable order (start, then end,
    /// then id so the result is stable across renders).
    public func spans(overlapping dates: ClosedRange<CalendarDate>) -> [Span] {
        board.spans
            .filter { $0.end >= dates.lowerBound && $0.start <= dates.upperBound }
            .sorted { a, b in
                if a.start != b.start { return a.start < b.start }
                if a.end != b.end { return a.end < b.end }
                return a.id < b.id
            }
    }
}
