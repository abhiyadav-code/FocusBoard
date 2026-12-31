//
//  TaskChange.swift
//  FocusBoardKit
//
//  The two things FocusBoard can change about a task, and what it reads out of
//  a task's notes.
//

import Foundation

public enum TaskChange: Hashable, Sendable {
    case completed(Bool)
    case due(CalendarDate?)

    /// The fields to PATCH. Google leaves out-of-body fields alone, so a change
    /// can never touch a title or notes.
    public var body: Data {
        let fields: [String: Any]
        switch self {
        case .completed(true): fields = ["status": "completed"]
        case .completed(false): fields = ["status": "needsAction", "completed": NSNull()]
        case .due(let day): fields = ["due": day.map(Self.timestamp) ?? NSNull()]
        }
        return (try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys)) ?? Data()
    }

    /// Google keeps the day and drops the time.
    static func timestamp(_ day: CalendarDate) -> String {
        String(format: "%04d-%02d-%02dT00:00:00.000Z", day.year, day.month, day.day)
    }
}

extension GoogleTasksSnapshot {

    public func task(_ id: String) -> GoogleTask? {
        lists.lazy.flatMap(\.tasks).first { $0.id == id }
    }

    /// The same tasks with one changed, so the window follows a click without
    /// waiting for the next sync.
    public func applying(_ change: TaskChange, toTask id: String) -> GoogleTasksSnapshot {
        GoogleTasksSnapshot(fetchedAt: fetchedAt, lists: lists.map { list in
            GoogleTaskList(id: list.id, title: list.title, tasks: list.tasks.map { task in
                guard task.id == id else { return task }
                var status = task.status, due = task.due
                switch change {
                case .completed(let done): status = done ? "completed" : "needsAction"
                case .due(let day): due = day.map(TaskChange.timestamp)
                }
                return GoogleTask(id: task.id, title: task.title, parent: task.parent, status: status,
                                  due: due, notes: task.notes, webViewLink: task.webViewLink,
                                  updated: task.updated)
            })
        })
    }
}

extension Item {

    /// The task's id in Google Tasks, or nil for work that only the plan knows.
    public var googleTaskId: String? {
        id.hasPrefix("gt:") ? String(id.dropFirst(3)) : nil
    }

    /// Web addresses written in the notes, each once. Nothing but http and https,
    /// because notes can be pasted from anywhere and a click opens these.
    public var noteLinks: [URL] {
        guard let note else { return [] }
        var seen = Set<URL>()
        return Self.webLinks(in: note).map(\.url).filter { seen.insert($0).inserted }
    }

    public static func webLinks(in text: String) -> [(range: Range<String.Index>, url: URL)] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard var url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  var range = Range(match.range, in: text) else { return nil }
            // "see example.com/apply: …" is punctuation, not part of the address.
            while text[range].hasSuffix(":"), let shorter = URL(string: String(url.absoluteString.dropLast())) {
                url = shorter
                range = range.lowerBound..<text.index(before: range.upperBound)
            }
            return (range, url)
        }
    }
}
