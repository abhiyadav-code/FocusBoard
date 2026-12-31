//
//  AppCalendarGrid.swift
//  FocusBoardViews
//
//  Five weeks that fill whatever space the window gives them. Every cell is a
//  seventh of the width, `WeekHeights` makes busy weeks taller than quiet ones,
//  and `DayCellLayout` decides what fits inside.
//

import SwiftUI
import FocusBoardKit

struct AppCalendarGrid: View {

    let presentation: FocusPresentation
    let scheduleDay: CalendarDate
    let dark: Bool
    let showDay: (CalendarDate) -> Void

    @Environment(\.boardScale) private var s

    private let gap: CGFloat = 4

    var body: some View {
        VStack(spacing: 4 * s) {
            HStack(spacing: gap) {
                ForEach(Array(presentation.weekdaySymbols.enumerated()), id: \.offset) { pair in
                    Text(pair.element).font(.system(size: 11 * s, weight: .semibold))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            GeometryReader { geo in
                let weeks = CGFloat(FocusPresentation.weekCount)
                let width = max((geo.size.width - gap * 6) / 7, 1)
                let heights = WeekHeights.heights(
                    busiest: (0..<FocusPresentation.weekCount).map { row in
                        presentation.cells(inWeek: row).map(\.items.count).max() ?? 0
                    },
                    cellWidth: width, available: max(geo.size.height - gap * (weeks - 1), 1), scale: s)
                VStack(spacing: gap) {
                    ForEach(0..<FocusPresentation.weekCount, id: \.self) { row in
                        week(presentation.cells(inWeek: row), width: width, height: heights[row],
                             layout: DayCellLayout(width: width, height: heights[row], scale: s))
                    }
                }
            }
        }
    }

    private func week(_ cells: [FocusCellModel], width: CGFloat, height: CGFloat,
                      layout: DayCellLayout) -> some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: gap) {
                ForEach(cells) { cell in
                    AppDayCell(cell: cell, layout: layout, presentation: presentation,
                               isInSchedule: cell.date == scheduleDay && !cell.isToday,
                               dark: dark, showDay: showDay)
                        .frame(width: width, height: height)
                }
            }
            if layout.showsBand {
                ForEach(ThemeRun.runs(in: cells)) { run in
                    let color = Palette.staticColor(hex: run.hex, dark: dark)
                    let length = CGFloat(run.length)
                    Text(run.label)
                        .font(.system(size: 10.5 * s, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(color)
                        .padding(.horizontal, 6 * s)
                        .frame(width: length * width + (length - 1) * gap - 6,
                               height: layout.bandHeight, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(color.opacity(dark ? 0.32 : 0.18)))
                        .offset(x: CGFloat(run.startColumn) * (width + gap) + 3,
                                y: layout.numeralHeight)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

private struct AppDayCell: View {

    let cell: FocusCellModel
    let layout: DayCellLayout
    let presentation: FocusPresentation
    /// The left column is showing this day.
    let isInSchedule: Bool
    let dark: Bool
    let showDay: (CalendarDate) -> Void

    @Environment(\.boardScale) private var s
    @State private var showsList = false
    @State private var hovering = false
    @State private var showsFocus = false
    @State private var hoveringBand = false

    private var wash: Color? { cell.focusHex.map { Palette.staticColor(hex: $0, dark: dark) } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(background)
            if hovering && !cell.items.isEmpty {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.05))
            }
            numeral.padding(.top, 3 * s).padding(.leading, 5 * s)
            if layout.showsBand, !cell.isPast { band }
            if layout.lineCapacity > 0 {
                titles.padding(.top, layout.tasksTop).padding(.horizontal, 5 * s)
            } else if !cell.dots.isEmpty {
                dots.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 4 * s)
            }
        }
        .opacity(cell.isPast ? 0.5 : 1)
        .contentShape(Rectangle())
        .onTapGesture { showsList = !cell.items.isEmpty }
        .onHover { hovering = $0 }
        .contextMenu {
            Button(cell.themeLabel == nil ? "Set Focus…" : "Edit Focus…") { showsFocus = true }
            Button("Show in Schedule") { showDay(cell.date) }
        }
        .background {
            // An anchor of its own: one view cannot present two popovers.
            Color.clear.popover(isPresented: $showsFocus, arrowEdge: .trailing) {
                FocusEditor(day: cell.date, presentation: presentation, dark: dark) { showsFocus = false }
            }
        }
        .popover(isPresented: $showsList, arrowEdge: .trailing) {
            if cell.items.count == 1 {
                TaskCard(item: cell.items[0], presentation: presentation, dark: dark) { showsList = false }
            } else {
                TaskListPopover(title: heading, items: cell.items, presentation: presentation, dark: dark)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(heading), \(cell.items.count) due")
    }

    /// Where the focus is written, which is also where it is changed. The coloured
    /// label itself is drawn once across the week, over this.
    private var band: some View {
        Button { showsFocus = true } label: {
            HStack(spacing: 4 * s) {
                if cell.themeLabel == nil, hoveringBand {
                    Image(systemName: "plus")
                    Text("Focus")
                }
                Spacer(minLength: 0)
                if cell.themeLabel != nil, hoveringBand { Image(systemName: "pencil") }
            }
            .font(.system(size: 10.5 * s, weight: .semibold)).lineLimit(1).foregroundStyle(.secondary)
            .padding(.horizontal, 6 * s)
            .frame(maxWidth: .infinity, minHeight: layout.bandHeight, maxHeight: layout.bandHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveringBand = $0 }
        .help(cell.themeLabel.map { "\($0)\nClick to change this focus" } ?? "Set a focus for this day")
        .padding(.top, layout.numeralHeight)
    }

    private var heading: String {
        cell.date.date().formatted(.dateTime.weekday(.wide).month().day())
    }

    private var numeral: some View {
        Button { showDay(cell.date) } label: { numeralLabel.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help("Show this day in the schedule")
    }

    private var numeralLabel: some View {
        HStack(spacing: 4 * s) {
            Text("\(cell.date.day)")
                .font(.system(size: 13 * s, weight: cell.isToday || cell.milestoneHex != nil ? .bold : .regular,
                              design: .rounded).monospacedDigit())
                .foregroundStyle(cell.isToday ? AnyShapeStyle(.white)
                    : cell.isWeekend || cell.isBlackout ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .padding(.horizontal, cell.isToday || isInSchedule ? 5 * s : 0)
                .background {
                    if cell.isToday { Capsule().fill(Color.accentColor) }
                    if isInSchedule { Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5 * s) }
                }
            if layout.showsBadges, let month = cell.monthLabel {
                Text(month).font(.system(size: 9 * s, weight: .bold)).foregroundStyle(.secondary)
            }
            if layout.showsBadges, let hex = cell.milestoneHex {
                Image(systemName: "flag.fill").font(.system(size: 8 * s))
                    .foregroundStyle(Palette.staticColor(hex: hex, dark: dark)).help("Milestone")
            }
        }
        .lineLimit(1).fixedSize()
    }

    private var titles: some View {
        let split = layout.split(count: cell.items.count)
        let lines = split.hidden > 0 ? 1 : layout.linesPerTitle(count: cell.items.count)
        return VStack(alignment: .leading, spacing: layout.taskGap) {
            ForEach(cell.items.prefix(split.titles)) { item in
                CellTask(item: item, lines: lines, layout: layout, presentation: presentation, dark: dark)
            }
            if split.hidden > 0 {
                Text(split.titles == 0 ? "\(split.hidden) tasks" : "+\(split.hidden) more")
                    .font(.system(size: 10.5 * s, weight: .medium)).foregroundStyle(.secondary)
                    .lineLimit(1).frame(height: layout.lineHeight)
            }
        }
    }

    @ViewBuilder
    private func dot(_ item: Item) -> some View {
        let color = Palette.staticColor(
            hex: Palette.hex(for: presentation.index.workstream(for: item)), dark: dark)
        if item.isOverdue(asOf: presentation.today) {
            Circle().strokeBorder(color, lineWidth: 1.3).frame(width: 6 * s, height: 6 * s)
        } else {
            Circle().fill(color).frame(width: 6 * s, height: 6 * s)
        }
    }

    private var dots: some View {
        HStack(spacing: 2.5 * s) {
            ForEach(cell.items.prefix(3)) { dot($0) }
            if cell.items.count > 3 {
                Text("+\(cell.items.count - 3)").font(.system(size: 9 * s)).foregroundStyle(.secondary).fixedSize()
            }
        }
    }

    private var background: Color {
        if let wash { return wash.opacity((dark ? 0.24 : 0.12) * (cell.isPast ? 0.5 : 1)) }
        return Color.primary.opacity(cell.isWeekend ? 0.02 : 0.045)
    }
}

/// A task inside a day. Its dot ticks it off, its title shows its card.
private struct CellTask: View {

    let item: Item
    let lines: Int
    let layout: DayCellLayout
    let presentation: FocusPresentation
    let dark: Bool

    @Environment(\.boardScale) private var s
    @Environment(\.taskActions) private var actions
    @State private var hovering = false
    @State private var showsCard = false

    var body: some View {
        let done = actions.done.contains(item.id)
        let color = Palette.staticColor(
            hex: Palette.hex(for: presentation.index.workstream(for: item)), dark: dark)
        HStack(alignment: .top, spacing: 6 * s) {
            TaskMark(item: item, color: color, overdue: item.isOverdue(asOf: presentation.today),
                     size: 6 * s, rowHovering: hovering)
                .padding(.top, 4 * s)
            Button { showsCard = true } label: {
                Text(item.title).font(.system(size: 11 * s)).lineLimit(lines)
                    .strikethrough(done).foregroundStyle(done ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: layout.lineHeight, alignment: .topLeading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.title)
            .popover(isPresented: $showsCard, arrowEdge: .trailing) {
                TaskCard(item: item, presentation: presentation, dark: dark) { showsCard = false }
            }
        }
        .onHover { hovering = $0 }
    }
}
