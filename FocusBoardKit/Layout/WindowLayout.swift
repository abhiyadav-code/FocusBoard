//
//  WindowLayout.swift
//  FocusBoardKit
//
//  The app window's geometry as plain arithmetic, so "does it resize well" is
//  a unit test across every size instead of a drag of the corner.
//
//  The rule is Calendar's: type stays the size type should be, and space buys
//  content. A bigger cell shows more task titles; a smaller one falls back to
//  dots. Nothing scales and nothing overlaps.
//

import Foundation

public struct WindowLayout: Hashable, Sendable {

    public static let minimumWidth: CGFloat = 520
    public static let minimumHeight: CGFloat = 480

    /// Schedule under the calendar, for a tall narrow window.
    public let isStacked: Bool
    /// Width of the left column when side by side.
    public let sidebarWidth: CGFloat
    /// Whether a priority may wrap to a second line.
    public let priorityLines: Int

    public init(width: CGFloat, height: CGFloat) {
        isStacked = width < 700 && height >= 680
        sidebarWidth = min(max(width * 0.31, 190), 380)
        priorityLines = height >= 560 ? 2 : 1
    }
}

/// What one day cell has room for.
public struct DayCellLayout: Hashable, Sendable {

    public static let numeralHeight: CGFloat = 22
    public static let bandHeight: CGFloat = 16
    public static let lineHeight: CGFloat = 16
    static let titleMinimumWidth: CGFloat = 60

    public let showsBand: Bool
    /// Room beside the date for the month name or a milestone flag.
    public let showsBadges: Bool
    /// Task lines that fit. Zero means dots.
    public let lineCapacity: Int

    public var tasksTop: CGFloat {
        Self.numeralHeight + (showsBand ? Self.bandHeight + 3 : 0)
    }

    public init(width: CGFloat, height: CGFloat) {
        showsBadges = width >= 54
        // The dots need 10 pt under the band, or the band goes.
        showsBand = height >= Self.numeralHeight + Self.bandHeight + 12
        let top = Self.numeralHeight + (showsBand ? Self.bandHeight + 3 : 0)
        let free = height - top - 3
        lineCapacity = width >= Self.titleMinimumWidth && free >= Self.lineHeight
            ? Int(free / Self.lineHeight) : 0
    }

    /// Titles to draw for `count` tasks, and how many the "+n more" line stands
    /// for. That line costs a row, so it is only spent when something is hidden.
    public func split(count: Int) -> (titles: Int, hidden: Int) {
        guard lineCapacity > 0, count > 0 else { return (0, count) }
        if count <= lineCapacity { return (count, 0) }
        return (lineCapacity - 1, count - lineCapacity + 1)
    }

    /// Lines each title may wrap to. A tall cell spends its height on reading
    /// whole titles once every task already has a row.
    public func linesPerTitle(count: Int) -> Int {
        guard count > 0 else { return 1 }
        return min(max(lineCapacity / count, 1), 4)
    }
}

/// A stretch of consecutive days in one week that share a theme, so the theme
/// is written once across all of them instead of truncated in each.
public struct ThemeRun: Hashable, Sendable, Identifiable {
    public let startColumn: Int
    public let length: Int
    public let label: String
    public let hex: String
    public var id: Int { startColumn }

    public static func runs(in week: [FocusCellModel]) -> [ThemeRun] {
        var runs: [ThemeRun] = []
        for (column, cell) in week.enumerated() {
            guard !cell.isPast, let label = cell.themeLabel, let hex = cell.focusHex else { continue }
            if let last = runs.last, last.label == label, last.hex == hex,
               last.startColumn + last.length == column {
                runs[runs.count - 1] = ThemeRun(startColumn: last.startColumn,
                                                length: last.length + 1, label: label, hex: hex)
            } else {
                runs.append(ThemeRun(startColumn: column, length: 1, label: label, hex: hex))
            }
        }
        return runs
    }
}

/// Side-by-side columns for meetings that overlap.
public struct PlacedEntry: Hashable, Sendable, Identifiable {
    public let entry: ScheduleEntry
    public let column: Int
    public let columnCount: Int
    public var id: String { entry.id }

    public static func place(_ entries: [ScheduleEntry]) -> [PlacedEntry] {
        let sorted = entries.filter { !$0.range.isEmpty }.sorted {
            ($0.range.start.minutes, -$0.range.end.minutes, $0.id)
                < ($1.range.start.minutes, -$1.range.end.minutes, $1.id)
        }
        var placed: [PlacedEntry] = []
        var cluster: [(entry: ScheduleEntry, column: Int)] = []
        var columnEnds: [Int] = []

        func flush() {
            placed += cluster.map {
                PlacedEntry(entry: $0.entry, column: $0.column, columnCount: columnEnds.count)
            }
            cluster = []
            columnEnds = []
        }

        for entry in sorted {
            let start = entry.range.start.minutes
            if let latest = columnEnds.max(), start >= latest { flush() }
            if let free = columnEnds.firstIndex(where: { $0 <= start }) {
                columnEnds[free] = entry.range.end.minutes
                cluster.append((entry, free))
            } else {
                columnEnds.append(entry.range.end.minutes)
                cluster.append((entry, columnEnds.count - 1))
            }
        }
        flush()
        return placed
    }
}
