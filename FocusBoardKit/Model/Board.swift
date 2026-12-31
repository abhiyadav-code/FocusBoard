//
//  Board.swift
//  FocusBoardKit
//
//  The data contract: what a plan file holds and what the window draws.
//
//  Decoding is forgiving. Unknown fields are ignored, unknown enum cases decode
//  to `.unknown`, and a missing optional is not an error, so a plan written by a
//  newer tool still opens.
//

import Foundation

// MARK: - Fail-soft enums

/// Decodes an unrecognised raw value to a fallback case instead of throwing.
///
/// Internal rather than private so the schedule types in `Schedule/` get the
/// same fail-soft decoding as the contract types here.
func decodeLenient<T: RawRepresentable>(
    _ decoder: any Decoder, fallback: T
) throws -> T where T.RawValue == String {
    let raw = try decoder.singleValueContainer().decode(String.self)
    return T(rawValue: raw) ?? fallback
}

public enum ItemKind: String, Codable, Sendable, CaseIterable {
    case task, milestone, prep, readout, meeting
    case unknown

    public init(from decoder: any Decoder) throws {
        self = try decodeLenient(decoder, fallback: .unknown)
    }
}

public enum ItemStatus: String, Codable, Sendable, CaseIterable {
    case open, done, blocked
    case unknown

    public init(from decoder: any Decoder) throws {
        self = try decodeLenient(decoder, fallback: .unknown)
    }
}

public enum SpanConfidence: String, Codable, Sendable, CaseIterable {
    /// The end date is settled. Renders solid.
    case confirmed
    /// The end date is somebody's estimate. Renders with a dashed trailing edge.
    ///
    /// An estimate drawn as a hard date is how plans quietly become wrong, so an
    /// unrecognised confidence falls back to `.proposed`.
    case proposed

    public init(from decoder: any Decoder) throws {
        self = try decodeLenient(decoder, fallback: .proposed)
    }
}

public enum SourceStatus: String, Codable, Sendable, CaseIterable {
    case ok, stale, error
    case unknown

    public init(from decoder: any Decoder) throws {
        self = try decodeLenient(decoder, fallback: .unknown)
    }
}

// MARK: - Entities

public struct Source: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let fetchedAt: Date?
    public let status: SourceStatus
    public let itemCount: Int?

    public init(id: String, label: String, fetchedAt: Date?, status: SourceStatus, itemCount: Int?) {
        self.id = id
        self.label = label
        self.fetchedAt = fetchedAt
        self.status = status
        self.itemCount = itemCount
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? id
        fetchedAt = (try? c.decodeIfPresent(String.self, forKey: .fetchedAt))
            .flatMap { $0.flatMap(Board.parseTimestamp) }
        status = try c.decodeIfPresent(SourceStatus.self, forKey: .status) ?? .unknown
        itemCount = try c.decodeIfPresent(Int.self, forKey: .itemCount)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encodeIfPresent(fetchedAt.map(Board.formatTimestamp), forKey: .fetchedAt)
        try c.encode(status, forKey: .status)
        try c.encodeIfPresent(itemCount, forKey: .itemCount)
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, fetchedAt, status, itemCount
    }
}

public struct Workstream: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    /// Leading emoji, split off the Google Tasks parent title. May be empty.
    public let glyph: String
    /// Hex string such as `#2F6FEB`. Resolved to a colour by `Palette`.
    public let color: String
    public let sourceParentId: String?
    public let order: Int

    public init(id: String, label: String, glyph: String = "", color: String,
                sourceParentId: String? = nil, order: Int = 0) {
        self.id = id
        self.label = label
        self.glyph = glyph
        self.color = color
        self.sourceParentId = sourceParentId
        self.order = order
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? id
        glyph = try c.decodeIfPresent(String.self, forKey: .glyph) ?? ""
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? Palette.fallbackHex
        sourceParentId = try c.decodeIfPresent(String.self, forKey: .sourceParentId)
        order = try c.decodeIfPresent(Int.self, forKey: .order) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, glyph, color, sourceParentId, order
    }
}

public struct Item: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let workstreamId: String
    /// Local calendar day. `nil` means undated.
    public let due: CalendarDate?
    public let kind: ItemKind
    public let status: ItemStatus
    public let note: String?
    public let source: String?
    public let url: String?
    /// The item's *primary* span, set by the plan producer.
    ///
    /// Note that this is not the whole story: an item can gate more than one
    /// deliverable, in which case it appears in several spans' `stepItemIds`
    /// while `spanId` names only one of them. Steps are therefore
    /// read from `Span.stepItemIds`, never by reverse lookup from here.
    /// See `BoardIndex.spanIds(gatedBy:)`.
    public let spanId: String?

    public init(id: String, title: String, workstreamId: String, due: CalendarDate?,
                kind: ItemKind = .task, status: ItemStatus = .open, note: String? = nil,
                source: String? = nil, url: String? = nil, spanId: String? = nil) {
        self.id = id
        self.title = title
        self.workstreamId = workstreamId
        self.due = due
        self.kind = kind
        self.status = status
        self.note = note
        self.source = source
        self.url = url
        self.spanId = spanId
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "(untitled)"
        workstreamId = try c.decodeIfPresent(String.self, forKey: .workstreamId) ?? ""
        due = try c.decodeIfPresent(CalendarDate.self, forKey: .due)
        kind = try c.decodeIfPresent(ItemKind.self, forKey: .kind) ?? .task
        status = try c.decodeIfPresent(ItemStatus.self, forKey: .status) ?? .open
        note = try c.decodeIfPresent(String.self, forKey: .note)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        spanId = try c.decodeIfPresent(String.self, forKey: .spanId)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, workstreamId, due, kind, status, note, source, url, spanId
    }

    public var isOpen: Bool { status == .open || status == .blocked }
    public var isDone: Bool { status == .done }

    public func isOverdue(asOf today: CalendarDate) -> Bool {
        guard isOpen, let due else { return false }
        return due < today
    }

    public var linkURL: URL? { url.flatMap(URL.init(string:)) }
}

public struct Span: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let workstreamId: String
    public let start: CalendarDate
    public let end: CalendarDate
    public let milestoneItemId: String?
    public let stepItemIds: [String]
    public let confidence: SpanConfidence
    /// Set by `FocusDays`, never by a file: its days were given one by one, so
    /// neither its milestone nor its open work decides them.
    public internal(set) var isFixed = false

    public init(id: String, label: String, workstreamId: String,
                start: CalendarDate, end: CalendarDate,
                milestoneItemId: String? = nil, stepItemIds: [String] = [],
                confidence: SpanConfidence = .confirmed) {
        self.id = id
        self.label = label
        self.workstreamId = workstreamId
        // A producer that emits an inverted range should not make the layout
        // draw a negative-width band.
        self.start = min(start, end)
        self.end = max(start, end)
        self.milestoneItemId = milestoneItemId
        self.stepItemIds = stepItemIds
        self.confidence = confidence
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        self.init(
            id: id,
            label: try c.decodeIfPresent(String.self, forKey: .label) ?? id,
            workstreamId: try c.decodeIfPresent(String.self, forKey: .workstreamId) ?? "",
            start: try c.decode(CalendarDate.self, forKey: .start),
            end: try c.decode(CalendarDate.self, forKey: .end),
            milestoneItemId: try c.decodeIfPresent(String.self, forKey: .milestoneItemId),
            stepItemIds: try c.decodeIfPresent([String].self, forKey: .stepItemIds) ?? [],
            confidence: try c.decodeIfPresent(SpanConfidence.self, forKey: .confidence) ?? .proposed
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, workstreamId, start, end, milestoneItemId, stepItemIds, confidence
    }

    public var days: [CalendarDate] { start.through(end) }

    public func covers(_ date: CalendarDate) -> Bool {
        date >= start && date <= end
    }
}

public struct Blackout: Codable, Hashable, Sendable {
    public let start: CalendarDate
    public let end: CalendarDate
    public let label: String

    public init(start: CalendarDate, end: CalendarDate, label: String) {
        self.start = min(start, end)
        self.end = max(start, end)
        self.label = label
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            start: try c.decode(CalendarDate.self, forKey: .start),
            end: try c.decode(CalendarDate.self, forKey: .end),
            label: try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        )
    }

    private enum CodingKeys: String, CodingKey { case start, end, label }

    public func covers(_ date: CalendarDate) -> Bool {
        date >= start && date <= end
    }
}

// MARK: - Board

public struct Board: Codable, Hashable, Sendable {

    /// The highest `schemaVersion` this build understands.
    public static let supportedSchemaVersion = 1

    public let schemaVersion: Int
    public let generatedAt: Date?
    public let timeZone: String?
    public let sources: [Source]
    public let workstreams: [Workstream]
    public let items: [Item]
    public let spans: [Span]
    public let blackouts: [Blackout]
    /// The schedule in the left column, read from the calendar.
    public let schedule: [ScheduleEntry]
    /// The span each day was given to, or nil for a day meant to have none.
    /// Set by `FocusDays`, never by a file.
    public internal(set) var chosenDays: [CalendarDate: String?] = [:]

    public init(schemaVersion: Int = Board.supportedSchemaVersion,
                generatedAt: Date? = nil,
                timeZone: String? = nil,
                sources: [Source] = [],
                workstreams: [Workstream] = [],
                items: [Item] = [],
                spans: [Span] = [],
                blackouts: [Blackout] = [],
                schedule: [ScheduleEntry] = []) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.timeZone = timeZone
        self.sources = sources
        self.workstreams = workstreams
        self.items = items
        self.spans = spans
        self.blackouts = blackouts
        self.schedule = schedule
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        generatedAt = (try? c.decodeIfPresent(String.self, forKey: .generatedAt))
            .flatMap { $0.flatMap(Board.parseTimestamp) }
        timeZone = try c.decodeIfPresent(String.self, forKey: .timeZone)
        sources = try c.decodeIfPresent([Source].self, forKey: .sources) ?? []
        workstreams = try c.decodeIfPresent([Workstream].self, forKey: .workstreams) ?? []
        items = try c.decodeIfPresent([Item].self, forKey: .items) ?? []
        spans = try c.decodeIfPresent([Span].self, forKey: .spans) ?? []
        blackouts = try c.decodeIfPresent([Blackout].self, forKey: .blackouts) ?? []
        schedule = try c.decodeIfPresent([ScheduleEntry].self, forKey: .schedule) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encodeIfPresent(generatedAt.map(Board.formatTimestamp), forKey: .generatedAt)
        try c.encodeIfPresent(timeZone, forKey: .timeZone)
        try c.encode(sources, forKey: .sources)
        try c.encode(workstreams, forKey: .workstreams)
        try c.encode(items, forKey: .items)
        try c.encode(spans, forKey: .spans)
        try c.encode(blackouts, forKey: .blackouts)
        try c.encode(schedule, forKey: .schedule)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, generatedAt, timeZone, sources, workstreams, items, spans, blackouts, schedule
    }

    public static let empty = Board()

    public var isEmpty: Bool { items.isEmpty && spans.isEmpty }

    // MARK: Timestamps
    //
    // `generatedAt` and `fetchedAt` are genuine instants, so unlike `due` they
    // are correct to convert. Both with and without fractional seconds appear
    // in the wild, so try both.

    static func parseTimestamp(_ raw: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFraction.date(from: raw) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }

    static func formatTimestamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }
}

// MARK: - Validation

public extension Board {

    struct Warning: Hashable, Sendable, CustomStringConvertible {
        public let kind: String
        public let detail: String
        public var description: String { "\(kind): \(detail)" }
    }

    /// Structural problems worth logging. Never fatal: the window draws
    /// whatever it can.
    func validate() -> [Warning] {
        var warnings: [Warning] = []
        let itemIds = Set(items.map(\.id))
        let spanIds = Set(spans.map(\.id))
        let workstreamIds = Set(workstreams.map(\.id))

        if schemaVersion > Board.supportedSchemaVersion {
            warnings.append(.init(kind: "schema",
                                  detail: "board is v\(schemaVersion), this build understands v\(Board.supportedSchemaVersion)"))
        }
        if itemIds.count != items.count {
            warnings.append(.init(kind: "duplicate-item-id", detail: "\(items.count - itemIds.count) duplicate item id(s)"))
        }
        for item in items {
            if !workstreamIds.contains(item.workstreamId) {
                warnings.append(.init(kind: "orphan-item", detail: "\(item.id) → missing workstream \(item.workstreamId)"))
            }
            if let s = item.spanId, !spanIds.contains(s) {
                warnings.append(.init(kind: "dangling-spanId", detail: "\(item.id) → missing span \(s)"))
            }
        }
        for span in spans {
            if !workstreamIds.contains(span.workstreamId) {
                warnings.append(.init(kind: "orphan-span", detail: "\(span.id) → missing workstream \(span.workstreamId)"))
            }
            if let m = span.milestoneItemId, !itemIds.contains(m) {
                warnings.append(.init(kind: "dangling-milestone", detail: "\(span.id) → missing item \(m)"))
            }
            for step in span.stepItemIds where !itemIds.contains(step) {
                warnings.append(.init(kind: "dangling-step", detail: "\(span.id) → missing item \(step)"))
            }
        }
        return warnings
    }
}
