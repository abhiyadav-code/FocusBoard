//
//  WindowLayout.swift
//  FocusBoardKit
//
//  The app window's geometry as plain arithmetic, so "does it resize well" is
//  a unit test across every size instead of a drag of the corner.
//
//  Space buys two things at once. Half of it goes to larger, better spaced type,
//  because a big window is usually read from further away; the other half goes
//  to content. Small windows keep standard Mac sizes and fall back to dots.
//

import Foundation

public struct WindowLayout: Hashable, Sendable {

    public static let minimumWidth: CGFloat = 520
    public static let minimumHeight: CGFloat = 480
    public static let maximumScale: CGFloat = 1.6

    /// Multiplies every text size and spacing. 1 up to the default window.
    public let scale: CGFloat
    /// Schedule under the calendar, for a tall narrow window.
    public let isStacked: Bool
    /// Width of the left column when side by side.
    public let sidebarWidth: CGFloat
    /// Whether a priority may wrap to a second line.
    public let priorityLines: Int

    public init(width: CGFloat, height: CGFloat) {
        isStacked = width < 700 && height >= 680
        scale = min(max(1 + (min(width / 1120, height / 720) - 1) * 0.5, 1), Self.maximumScale)
        sidebarWidth = min(max(width * 0.31, 190), 380 + (scale - 1) * 200)
        priorityLines = height >= 560 ? 2 : 1
    }
}

/// What one day cell has room for.
public struct DayCellLayout: Hashable, Sendable {

    static let titleMinimumWidth: CGFloat = 60

    public let scale: CGFloat
    public let showsBand: Bool
    /// Room beside the date for the month name or a milestone flag.
    public let showsBadges: Bool
    /// Tasks that fit at one line each. Zero means dots.
    public let lineCapacity: Int
    /// Height left for tasks.
    let free: CGFloat

    public var numeralHeight: CGFloat { 22 * scale }
    public var bandHeight: CGFloat { 16 * scale }
    /// One line of task text.
    public var lineHeight: CGFloat { 14 * scale }
    /// Space between two tasks. Grows faster than the text, so a wrapped title
    /// reads as one task and not as two.
    public var taskGap: CGFloat { 3 + (scale - 1) * 10 }

    public var tasksTop: CGFloat { numeralHeight + (showsBand ? bandHeight + 3 + taskGap / 2 : 0) }

    public init(width: CGFloat, height: CGFloat, scale: CGFloat = 1) {
        self.scale = scale
        let numeral = 22 * scale, band = 16 * scale, line = 14 * scale, gap = 3 + (scale - 1) * 10
        showsBadges = width >= 54 * scale
        // The dots need 10 pt under the band, or the band goes.
        showsBand = height >= numeral + band + 12 * scale
        free = max(height - numeral - (showsBand ? band + 3 + gap / 2 : 0) - 3, 0)
        lineCapacity = width >= Self.titleMinimumWidth * scale && free >= line
            ? Int((free + gap) / (line + gap)) : 0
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
        let text = free - taskGap * CGFloat(count - 1)
        return min(max(Int(text / (lineHeight * CGFloat(count))), 1), 4)
    }
}

/// How tall each week is. Weeks with a lot due borrow height from quiet ones, so
/// a crowded day lists its tasks while an empty week does not hold blank space.
public enum WeekHeights {

    /// - Parameter busiest: for each week, the most tasks on any one of its days.
    public static func heights(busiest: [Int], cellWidth: CGFloat, available: CGFloat,
                               scale: CGFloat = 1) -> [CGFloat] {
        guard !busiest.isEmpty else { return [] }
        let count = CGFloat(busiest.count)
        let equal = max(available / count, 1)
        // Cells this narrow show dots, which need no extra height.
        guard cellWidth >= DayCellLayout.titleMinimumWidth * scale else { return busiest.map { _ in equal } }
        let base = max(equal * 0.6, min(equal, 50 * scale))
        let gap = 3 + (scale - 1) * 10
        // Room for two lines a task, up to twice an even share.
        let needs = busiest.map { tasks -> CGFloat in
            guard tasks > 0 else { return 0 }
            let wanted = 38 * scale + 6 + gap / 2 + CGFloat(tasks) * (28 * scale + gap) - gap
            return max(min(wanted, equal * 2) - base, 0)
        }
        let spare = available - base * count
        let total = needs.reduce(0, +)
        if total <= spare { return needs.map { base + $0 + (spare - total) / count } }
        return needs.map { base + spare * $0 / total }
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
