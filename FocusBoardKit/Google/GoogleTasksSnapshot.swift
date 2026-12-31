//
//  GoogleTasksSnapshot.swift
//  FocusBoardKit
//
//  What the Google Tasks API returned, and how it becomes a board.
//
//  Pure: no network and no credentials here, so the mapping is testable and the
//  last good snapshot can be cached and shown the moment the app opens.
//
//  The shape in Google Tasks: top-level tasks are project groups, their subtasks
//  are the work. A top-level task with no subtasks is work in its own right and
//  hangs off a workstream named after its list.
//

import Foundation

public struct GoogleTask: Codable, Hashable, Sendable {
    public let id: String
    public let title: String?
    public let parent: String?
    public let status: String?
    /// RFC 3339, always UTC midnight. Only the first ten characters mean
    /// anything; `CalendarDate(iso:)` reads exactly those.
    public let due: String?
    public let notes: String?
    public let webViewLink: String?
    /// RFC 3339, so later sorts after earlier.
    public let updated: String?

    public init(id: String, title: String?, parent: String? = nil, status: String? = "needsAction",
                due: String? = nil, notes: String? = nil, webViewLink: String? = nil,
                updated: String? = nil) {
        self.id = id
        self.title = title
        self.parent = parent
        self.status = status
        self.due = due
        self.notes = notes
        self.webViewLink = webViewLink
        self.updated = updated
    }
}

public struct GoogleTaskList: Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public var tasks: [GoogleTask]

    public init(id: String, title: String, tasks: [GoogleTask]) {
        self.id = id
        self.title = title
        self.tasks = tasks
    }
}

public struct GoogleTasksSnapshot: Codable, Hashable, Sendable {
    public let fetchedAt: Date
    public let lists: [GoogleTaskList]

    public init(fetchedAt: Date, lists: [GoogleTaskList]) {
        self.fetchedAt = fetchedAt
        self.lists = lists
    }

    /// The list a task is in, which Google needs to change it.
    public func listId(ofTask id: String) -> String? {
        lists.first { $0.tasks.contains { $0.id == id } }?.id
    }
}

// MARK: - Mapping

public enum LiveBoard {

    /// Colours for project groups the plan has never heard of, in the order
    /// they appear, so a new group is distinguishable the day it is created.
    static let extraColors = ["#C08A2E", "#2A9DB0", "#A0522D", "#5F8A3A", "#C2557A", "#5566CC"]

    /// Google Tasks for what exists, the plan for focus spans, the calendar for
    /// the schedule.
    public static func compose(snapshot: GoogleTasksSnapshot,
                               plan: Board,
                               schedule: [ScheduleEntry],
                               now: Date = Date()) -> Board {
        let live = board(from: snapshot, plan: plan)
        let liveIds = Set(live.items.map(\.id))

        // `Merge` keeps plan items Google Tasks lacks, as work not yet filed.
        // A `gt:` id that is missing is the opposite case: it was filed, and has
        // since been completed or deleted. Keeping it would bring it back.
        let decorations = Board(
            generatedAt: plan.generatedAt,
            timeZone: plan.timeZone,
            workstreams: plan.workstreams,
            items: plan.items.filter { liveIds.contains($0.id) || !$0.id.hasPrefix("gt:") },
            spans: plan.spans,
            blackouts: plan.blackouts
        )
        let merged = Merge.board(googleTasks: live, planFile: decorations, now: now)
        return Board(schemaVersion: merged.schemaVersion,
                     generatedAt: snapshot.fetchedAt,
                     timeZone: TimeZone.current.identifier,
                     sources: merged.sources,
                     workstreams: merged.workstreams,
                     items: merged.items,
                     spans: merged.spans,
                     blackouts: merged.blackouts,
                     schedule: schedule)
    }

    static func board(from snapshot: GoogleTasksSnapshot, plan: Board) -> Board {
        let planned = Dictionary(
            plan.workstreams.compactMap { ws in ws.sourceParentId.map { ($0, ws) } },
            uniquingKeysWith: { first, _ in first })

        var workstreams: [Workstream] = []
        var items: [Item] = []
        var extras = 0

        func addWorkstream(id: String, title: String, parentId: String?) {
            let (glyph, label) = split(title: title)
            let known = parentId.flatMap { planned[$0] }
            let color: String
            if let known {
                color = known.color
            } else {
                color = extraColors[extras % extraColors.count]
                extras += 1
            }
            workstreams.append(Workstream(id: known?.id ?? id, label: label, glyph: glyph,
                                          color: color, sourceParentId: parentId,
                                          order: known?.order ?? 100 + extras))
        }

        for list in snapshot.lists where !FocusDays.isFocusList(list.title) {
            let open = list.tasks.filter { $0.status != "completed" }
            let parentIds = Set(open.compactMap(\.parent))
            var workstreamByParent: [String: String] = [:]

            for task in open where task.parent == nil {
                // A known group stays a group once its last subtask is done.
                guard parentIds.contains(task.id) || planned[task.id] != nil else { continue }
                let id = planned[task.id]?.id ?? "gt-group:\(task.id)"
                workstreamByParent[task.id] = id
                addWorkstream(id: id, title: task.title ?? "Untitled", parentId: task.id)
            }

            let looseId = "gt-list:\(list.id)"
            var needsLoose = false
            for task in open where workstreamByParent[task.id] == nil {
                let title = (task.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                let workstreamId = task.parent.flatMap { workstreamByParent[$0] } ?? looseId
                if workstreamId == looseId { needsLoose = true }
                items.append(Item(id: "gt:\(task.id)", title: title, workstreamId: workstreamId,
                                  due: task.due.flatMap { CalendarDate(iso: $0) },
                                  note: task.notes, source: Merge.SourceID.googleTasks,
                                  url: link(for: task)))
            }
            if needsLoose { addWorkstream(id: looseId, title: list.title, parentId: nil) }
        }

        return Board(generatedAt: snapshot.fetchedAt,
                     sources: [Source(id: Merge.SourceID.googleTasks, label: "Google Tasks",
                                      fetchedAt: snapshot.fetchedAt, status: .ok,
                                      itemCount: items.count)],
                     workstreams: workstreams,
                     items: items)
    }

    /// The API's own link when it sent one. Otherwise the same address built by
    /// hand: a task id is the web app's id in base64.
    static func link(for task: GoogleTask) -> String? {
        if let link = task.webViewLink, link.hasPrefix("https://") { return link }
        var encoded = task.id.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded),
              let webId = String(data: data, encoding: .utf8),
              !webId.isEmpty,
              webId.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return "https://tasks.google.com/" }
        return "https://tasks.google.com/task/\(webId)"
    }

    /// "🌐 Website — relaunch" → ("🌐", "Website").
    static func split(title: String) -> (glyph: String, label: String) {
        var rest = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var glyph = ""
        if let first = rest.first, !first.isASCII, !first.isLetter, !first.isNumber {
            glyph = String(first)
            rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        let label = rest.components(separatedBy: " — ").first ?? rest
        return (glyph, label.isEmpty ? title : label)
    }
}
