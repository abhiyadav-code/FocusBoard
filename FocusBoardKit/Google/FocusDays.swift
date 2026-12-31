//
//  FocusDays.swift
//  FocusBoardKit
//
//  The focus of each day, kept in a Google Tasks list called "Focus days". That
//  puts it on every computer and phone you use, and within reach of any
//  assistant that can edit a task.
//
//  One task is one day: the title is the focus, the due date is the day, and
//  the notes hold "Area: <name>". One task without a date, "FocusBoard
//  settings", holds the areas' names and colours.
//
//  An assistant signs what it plans with "Planned by <name>: <date> <title>".
//  Once the title or the date no longer matches that line, someone else changed
//  the day, and the assistant leaves it alone. Days changed here lose the line.
//

import Foundation

public struct FocusDays: Hashable, Sendable {

    public static let listTitle = "Focus days"
    public static let settingsTitle = "FocusBoard settings"
    /// Where a focus without an area goes.
    static let noArea = "Other"
    /// The title of a day that is meant to have no focus.
    public static let noFocus = "No focus"

    /// What one day is for.
    public struct Entry: Hashable, Sendable, Identifiable {
        /// The Google task's id, or one starting "new:" until it has been saved.
        public internal(set) var id: String
        public internal(set) var day: CalendarDate
        /// Nil for a day without a focus.
        public internal(set) var name: String?
        public internal(set) var area: String?
        /// The assistant that planned this day, unless it was changed since.
        public internal(set) var planner: String?
        /// Anything else in the notes, kept as it is.
        public internal(set) var detail: String = ""
    }

    /// An area whose name, colour or presence is set here.
    public struct Area: Hashable, Sendable {
        public internal(set) var label: String
        public internal(set) var color: String
        /// The project in Google Tasks it stands for. Nil for an area of its own.
        public internal(set) var project: String?
        public internal(set) var isRemoved = false
    }

    public internal(set) var listId: String?
    public internal(set) var settingsId: String?
    public private(set) var entries: [Entry] = []
    public private(set) var areas: [Area] = []
    public private(set) var breaks: [Blackout] = []
    private var otherSettings: [String] = []

    public init() {}

    /// Whether this decides the focus, rather than a plan file.
    public var isInUse: Bool { listId != nil || !entries.isEmpty || !areas.isEmpty }

    public static func isFocusList(_ title: String) -> Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == listTitle.lowercased()
    }

    // MARK: Reading

    public init(_ snapshot: GoogleTasksSnapshot) {
        guard let list = snapshot.lists.first(where: { Self.isFocusList($0.title) }) else { return }
        listId = list.id
        var best: [CalendarDate: (entry: Entry, updated: String)] = [:]
        for task in list.tasks {
            let title = Self.oneLine(task.title ?? "")
            guard let day = task.due.flatMap({ CalendarDate(iso: $0) }) else {
                if title.lowercased() == Self.settingsTitle.lowercased(), settingsId == nil {
                    settingsId = task.id
                    readSettings(task.notes ?? "")
                }
                continue
            }
            guard !title.isEmpty else { continue }
            let entry = Entry(id: task.id, day: day, title: title, notes: task.notes ?? "")
            entries.append(entry)
            // Two entries for one day: yours first, then the newer one.
            let updated = task.updated ?? ""
            if let other = best[day] {
                let wins = (entry.planner == nil) != (other.entry.planner == nil)
                    ? entry.planner == nil : updated > other.updated
                if !wins { continue }
            }
            best[day] = (entry, updated)
        }
        winners = best.mapValues(\.entry.id)
        sort()
    }

    /// Which entry decides a day that has several.
    private var winners: [CalendarDate: String] = [:]

    public func entry(on day: CalendarDate) -> Entry? {
        entries.first { $0.day == day && (winners[day] == nil || $0.id == winners[day]) }
            ?? entries.first { $0.day == day }
    }

    private mutating func sort() { entries.sort { ($0.day, $0.id) < ($1.day, $1.id) } }

    private mutating func readSettings(_ notes: String) {
        for line in notes.components(separatedBy: .newlines) {
            if let value = Self.value(of: "Area", in: line) {
                let parts = value.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard let label = parts.first, !label.isEmpty else { continue }
                var area = Area(label: label, color: Palette.fallbackHex)
                for part in parts.dropFirst() {
                    if part.lowercased() == "removed" { area.isRemoved = true }
                    else if part.lowercased().hasPrefix("project ") { area.project = String(part.dropFirst(8)) }
                    else if Palette.RGB(hex: part) != nil { area.color = part }
                }
                areas.append(area)
            } else if let value = Self.value(of: "Break", in: line) {
                let parts = value.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                let days = (parts.first ?? "").components(separatedBy: " to ").compactMap { CalendarDate(iso: $0) }
                guard let first = days.first, let last = days.last else { otherSettings.append(line); continue }
                breaks.append(Blackout(start: first, end: last, label: parts.dropFirst().first ?? ""))
            } else if line != Self.settingsIntro {
                otherSettings.append(line)
            }
        }
        while otherSettings.last?.isEmpty == true { otherSettings.removeLast() }
    }

    private static let settingsIntro = "Names and colors of the focus areas in FocusBoard, one per line."

    var settingsNotes: String {
        let lines = areas.map { area in
            (["Area: \(area.label)", area.color] + (area.project.map { ["project \($0)"] } ?? [])
                + (area.isRemoved ? ["removed"] : [])).joined(separator: " | ")
        } + breaks.map { "Break: \($0.start) to \($0.end)" + ($0.label.isEmpty ? "" : " | \($0.label)") }
        return ([Self.settingsIntro] + lines + otherSettings).joined(separator: "\n")
    }

    static func value(of key: String, in line: String) -> String? {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.lowercased().hasPrefix(key.lowercased() + ":") else { return nil }
        return line.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
    }

    static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Area names share a line with other fields.
    private static func areaName(_ text: String) -> String {
        oneLine(text.replacingOccurrences(of: "|", with: "/"))
    }

    private static func same(_ a: String?, _ b: String?) -> Bool {
        a?.trimmingCharacters(in: .whitespaces).lowercased() == b?.trimmingCharacters(in: .whitespaces).lowercased()
    }

    // MARK: Starting the list

    /// The focus days in view, for the first change you make before a list exists.
    /// Nothing that is on the board disappears when the list takes over.
    public init(startingFrom p: FocusPresentation) {
        for cell in p.cells where cell.date >= p.today {
            guard let focus = p.focus(on: cell.date) else { continue }
            entries.append(Entry(id: Self.newId(), day: cell.date, name: focus.label,
                                 area: p.index.workstream(for: focus)?.label, planner: "FocusBoard"))
        }
        areas = p.board.workstreams.filter { !$0.id.hasPrefix("mine:") }.map {
            Area(label: Self.areaName($0.label), color: Palette.hex(for: $0), project: $0.sourceParentId ?? $0.id)
        }
        breaks = p.board.blackouts.filter { $0.end >= p.today }
    }

    static func newId() -> String { "new:" + UUID().uuidString.lowercased() }

    // MARK: Changing days

    /// Gives every workday from `start` to `end` to one focus.
    ///
    /// - Parameters:
    ///   - replacing: the days this focus had before. Those outside the range are
    ///     freed, except past ones, which only follow the new name.
    ///   - keeping: days inside the range that stay with another focus.
    public mutating func save(_ name: String, area: String, from start: CalendarDate, to end: CalendarDate,
                              replacing: [CalendarDate] = [], keeping: Set<CalendarDate> = [],
                              today: CalendarDate) {
        let range = start.through(max(start, end))
        // A range of nothing but weekend was chosen on purpose.
        let workdays = range.filter { !$0.isWeekend }
        let days = (workdays.isEmpty ? range : workdays).filter { !keeping.contains($0) }
        let settled = replacing.filter { $0 < today && $0 < start }
        // A moved focus keeps its task, so whatever its notes hold moves along.
        var spare = replacing.filter { !days.contains($0) && !settled.contains($0) }.compactMap { entry(on: $0) }
        var moved: Set<CalendarDate> = []
        for day in settled + days {
            if !replacing.contains(day), !spare.isEmpty {
                var entry = spare.removeFirst()
                entries.removeAll { [old = entry.day] in $0.day == day || $0.day == old }
                entry.day = day
                entries.append(entry)
                winners[day] = nil
                moved.insert(day)
            }
            put(name, area: area, on: day, keepingNotes: replacing.contains(day) || moved.contains(day))
        }
        for left in spare { entries.removeAll { $0.day == left.day } }
        sort()
    }

    /// Gives one day to a focus, or to none.
    public mutating func set(_ name: String?, area: String? = nil, on day: CalendarDate) {
        put(name, area: area, on: day, keepingNotes: Self.same(entry(on: day)?.name, name))
    }

    private mutating func put(_ name: String?, area: String?, on day: CalendarDate, keepingNotes: Bool) {
        var changed = entry(on: day) ?? Entry(id: Self.newId(), day: day)
        // Notes about another focus do not belong to this one.
        if !keepingNotes { changed.detail = "" }
        changed.name = name.map(Self.oneLine)
        changed.area = name == nil ? nil : area.map(Self.areaName)
        changed.planner = nil
        entries.removeAll { $0.day == day }
        entries.append(changed)
        winners[day] = nil
        sort()
    }

    /// Takes the focus off these days. They are marked rather than emptied, so
    /// that an assistant does not fill them again.
    public mutating func clear(_ days: [CalendarDate], today: CalendarDate) {
        let ahead = days.filter { $0 >= today }
        for day in ahead.isEmpty ? days : ahead { set(nil, on: day) }
    }

    // MARK: Changing areas

    /// Adds an area and returns its id on the board.
    @discardableResult
    public mutating func addArea(_ label: String, color: String) -> String {
        var name = Self.areaName(label), n = 2
        while areas.contains(where: { Self.same($0.label, name) }) {
            name = "\(Self.areaName(label)) \(n)"
            n += 1
        }
        areas.append(Area(label: name, color: color))
        return Self.boardId(ofArea: name)
    }

    static func boardId(ofArea label: String) -> String { "mine:" + label.lowercased() }

    private func index(of area: Workstream) -> Int? {
        areas.firstIndex { known in
            guard let project = known.project else {
                return area.id.hasPrefix("mine:") && Self.same(known.label, area.label)
            }
            return project == area.sourceParentId || project == area.id
        }
    }

    public mutating func change(_ area: Workstream, label: String? = nil, color: String? = nil) {
        let label = label.map(Self.areaName)
        let i = index(of: area) ?? {
            areas.append(Area(label: Self.areaName(area.label), color: Palette.hex(for: area),
                              project: area.id.hasPrefix("mine:") ? nil : area.sourceParentId ?? area.id))
            return areas.count - 1
        }()
        areas[i].isRemoved = false
        if let color { areas[i].color = color }
        if let label, !label.isEmpty {
            areas[i].label = label
            for e in entries.indices where entries[e].isIn(area.label) { entries[e].area = label }
        }
    }

    /// Also drops its focus days that are still ahead.
    public mutating func remove(_ area: Workstream, today: CalendarDate) {
        entries.removeAll { $0.day >= today && $0.isIn(area.label) }
        if area.id.hasPrefix("mine:") {
            index(of: area).map { _ = areas.remove(at: $0) }
        } else {
            change(area)
            index(of: area).map { areas[$0].isRemoved = true }
        }
    }

    public var removedAreas: [Area] { areas.filter(\.isRemoved) }

    public mutating func restore(_ area: Area) {
        for i in areas.indices where areas[i].project == area.project { areas[i].isRemoved = false }
    }

    // MARK: Applying

    /// The board with these focus days on it. A plan file's own are left out.
    public func applied(to board: Board) -> Board {
        guard isInUse else { return board }

        var workstreams: [Workstream] = []
        var ids: [String: String] = [:]
        var removed = Set<String>()
        for area in board.workstreams {
            let known = index(of: area).map { ($0, areas[$0]) }
            if known?.1.isRemoved == true { removed.formUnion([area.label.lowercased(), known!.1.label.lowercased()]); continue }
            let label = known?.1.label ?? area.label
            workstreams.append(Workstream(id: area.id, label: label, glyph: area.glyph,
                                          color: known?.1.color ?? area.color, sourceParentId: area.sourceParentId,
                                          order: known?.0 ?? 100 + area.order))
            // The project's own name still finds it after a rename.
            ids[area.label.lowercased()] = area.id
        }
        for area in workstreams { ids[area.label.lowercased()] = area.id }
        func add(_ label: String, color: String, order: Int) {
            guard ids[label.lowercased()] == nil else { return }
            let id = Self.boardId(ofArea: label)
            ids[label.lowercased()] = id
            workstreams.append(Workstream(id: id, label: label, color: color, order: order))
        }
        for (i, area) in areas.enumerated() where area.project == nil && !area.isRemoved {
            add(area.label, color: area.color, order: i)
        }

        // One focus over consecutive workdays is one band, whatever the weekend
        // in between.
        var spans: [Span] = []
        var chosen: [CalendarDate: String?] = [:]
        var last: (name: String, area: String, first: CalendarDate, end: CalendarDate, id: String)?
        func close() {
            guard let run = last else { return }
            let steps = board.items.filter { item in
                item.isOpen && item.workstreamId == run.area && (item.due.map { $0 <= run.end } ?? false)
            }.sorted(by: FocusPresentation.dueThenTitle)
            var span = Span(id: run.id, label: run.name, workstreamId: run.area, start: run.first, end: run.end,
                            stepItemIds: steps.map(\.id))
            span.isFixed = true
            spans.append(span)
            last = nil
        }
        for day in Set(entries.map(\.day)).sorted() {
            guard let entry = entry(on: day), let name = entry.name else { close(); chosen[day] = .some(nil); continue }
            let area = entry.area ?? Self.noArea
            if removed.contains(area.lowercased()) { close(); continue }
            // A name nobody has set up yet, from a phone or an assistant.
            add(area, color: entry.area == nil ? Palette.fallbackHex
                    : LiveBoard.extraColors[workstreams.count % LiveBoard.extraColors.count], order: 1000 + workstreams.count)
            let id = ids[area.lowercased()]!
            if let run = last, Self.same(run.name, name), run.area == id,
               (run.end.dayNumber + 1..<day.dayNumber).allSatisfy({ CalendarDate(dayNumber: $0).isWeekend }) {
                last = (name, id, run.first, day, run.id)
            } else {
                close()
                last = (name, id, day, day, "day:\(day)")
            }
            chosen[day] = last!.id
        }
        close()

        workstreams.sort { ($0.order, $0.label) < ($1.order, $1.label) }
        var out = Board(schemaVersion: board.schemaVersion, generatedAt: board.generatedAt, timeZone: board.timeZone,
                        sources: board.sources, workstreams: workstreams, items: board.items, spans: spans,
                        blackouts: breaks.isEmpty ? board.blackouts : breaks, schedule: board.schedule)
        out.chosenDays = chosen
        return out
    }
}

// MARK: - Tasks

extension FocusDays.Entry {

    init(id: String, day: CalendarDate, title: String, notes: String) {
        self.init(id: id, day: day)
        name = title.lowercased() == FocusDays.noFocus.lowercased() ? nil : title
        var rest: [String] = []
        for line in notes.components(separatedBy: .newlines) {
            if area == nil, let value = FocusDays.value(of: "Area", in: line), !value.isEmpty {
                area = value
            } else if line.lowercased().hasPrefix("planned by "), let colon = line.firstIndex(of: ":") {
                let plan = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if plan == "\(day) \(title)" {
                    planner = String(line[..<colon].dropFirst(11)).trimmingCharacters(in: .whitespaces)
                }
            } else {
                rest.append(line)
            }
        }
        detail = rest.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var title: String { name ?? FocusDays.noFocus }

    func isIn(_ label: String) -> Bool {
        name != nil && (area ?? FocusDays.noArea).lowercased() == label.lowercased()
    }

    var notes: String {
        [area.map { "Area: \($0)" }, planner.map { "Planned by \($0): \(day) \(title)" },
         detail.isEmpty ? nil : detail].compactMap { $0 }.joined(separator: "\n")
    }
}

/// One write to the "Focus days" list.
public enum FocusWrite: Hashable, Sendable {
    /// `key` is the entry's temporary id, or nil for the settings.
    case add(key: String?, title: String, day: CalendarDate?, notes: String)
    case update(id: String, title: String, day: CalendarDate?, notes: String)
    case delete(id: String)

    /// The fields to send. Google leaves the ones not sent alone.
    public var body: Data? {
        switch self {
        case .delete: return nil
        case .add(_, let title, let day, let notes), .update(_, let title, let day, let notes):
            var fields = ["title": title, "notes": notes]
            fields["due"] = day.map(TaskChange.timestamp)
            return try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys)
        }
    }
}

public extension FocusDays {

    /// What to write so that the list, last seen as `saved`, becomes this.
    func writes(from saved: FocusDays) -> [FocusWrite] {
        var out: [FocusWrite] = []
        let before = Dictionary(saved.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in entries where before[entry.id] != entry {
            out.append(before[entry.id] == nil
                ? .add(key: entry.id, title: entry.title, day: entry.day, notes: entry.notes)
                : .update(id: entry.id, title: entry.title, day: entry.day, notes: entry.notes))
        }
        if settingsNotes != saved.settingsNotes {
            out.append(saved.settingsId.map { .update(id: $0, title: Self.settingsTitle, day: nil, notes: settingsNotes) }
                ?? .add(key: nil, title: Self.settingsTitle, day: nil, notes: settingsNotes))
        }
        // Last, so that a failure half way leaves too much rather than too little.
        let kept = Set(entries.map(\.id))
        out += saved.entries.filter { !kept.contains($0.id) }.map { .delete(id: $0.id) }
        return out
    }

    /// Google's id for something that was just added.
    mutating func adopt(_ id: String, for key: String?) {
        guard let key else { settingsId = id; return }
        for i in entries.indices where entries[i].id == key { entries[i].id = id }
    }

    /// Where the list and its settings are, which an older version may not know.
    mutating func adopt(placeOf saved: FocusDays) {
        listId = saved.listId
        settingsId = saved.settingsId ?? settingsId
    }

    mutating func adopt(list id: String) { listId = id }
}

public extension CalendarDate {
    var isWeekend: Bool { weekday == 1 || weekday == 7 }
}
