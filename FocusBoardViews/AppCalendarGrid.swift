//
//  AppCalendarGrid.swift
//  FocusBoardViews
//
//  Five weeks that fill whatever space the window gives them. Every cell is
//  exactly a seventh of the width and a fifth of the height; `DayCellLayout`
//  decides what fits inside.
//

import SwiftUI
import FocusBoardKit

struct AppCalendarGrid: View {

    let presentation: FocusPresentation
    let dark: Bool
    let open: (URL) -> Void

    private let gap: CGFloat = 4

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: gap) {
                ForEach(Array(presentation.weekdaySymbols.enumerated()), id: \.offset) { pair in
                    Text(pair.element).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            GeometryReader { geo in
                let weeks = CGFloat(FocusPresentation.weekCount)
                let width = max((geo.size.width - gap * 6) / 7, 1)
                let height = max((geo.size.height - gap * (weeks - 1)) / weeks, 1)
                let layout = DayCellLayout(width: width, height: height)
                VStack(spacing: gap) {
                    ForEach(0..<FocusPresentation.weekCount, id: \.self) { row in
                        week(presentation.cells(inWeek: row), width: width, height: height, layout: layout)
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
                               dark: dark, open: open)
                        .frame(width: width, height: height)
                }
            }
            if layout.showsBand {
                ForEach(ThemeRun.runs(in: cells)) { run in
                    let color = Palette.staticColor(hex: run.hex, dark: dark)
                    let length = CGFloat(run.length)
                    Text(run.label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(color)
                        .padding(.horizontal, 6)
                        .frame(width: length * width + (length - 1) * gap - 6,
                               height: DayCellLayout.bandHeight, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(color.opacity(dark ? 0.32 : 0.18)))
                        .offset(x: CGFloat(run.startColumn) * (width + gap) + 3,
                                y: DayCellLayout.numeralHeight)
                        .help(run.label)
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
    let dark: Bool
    let open: (URL) -> Void

    @State private var showsList = false
    @State private var hovering = false

    private var wash: Color? { cell.focusHex.map { Palette.staticColor(hex: $0, dark: dark) } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(background)
            if hovering && !cell.items.isEmpty {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.05))
            }
            numeral.padding(.top, 3).padding(.leading, 5)
            if layout.lineCapacity > 0 {
                titles.padding(.top, layout.tasksTop).padding(.horizontal, 5)
            } else if !cell.dots.isEmpty {
                dots.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 4)
            }
        }
        .opacity(cell.isPast ? 0.5 : 1)
        .contentShape(Rectangle())
        .onTapGesture(perform: activate)
        .onHover { hovering = $0 }
        .popover(isPresented: $showsList, arrowEdge: .trailing) {
            TaskListPopover(title: heading, items: cell.items, presentation: presentation,
                            dark: dark, open: open)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(heading), \(cell.items.count) due")
    }

    private var heading: String {
        cell.date.date().formatted(.dateTime.weekday(.wide).month().day())
    }

    /// One task opens it. Several ask which.
    private func activate() {
        if cell.items.count == 1, let url = cell.items[0].linkURL {
            open(url)
        } else if cell.items.count > 1 {
            showsList = true
        }
    }

    private var numeral: some View {
        HStack(spacing: 4) {
            Text("\(cell.date.day)")
                .font(.system(size: 13, weight: cell.isToday || cell.milestoneHex != nil ? .bold : .regular,
                              design: .rounded).monospacedDigit())
                .foregroundStyle(cell.isToday ? AnyShapeStyle(.white)
                    : cell.isWeekend || cell.isBlackout ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .padding(.horizontal, cell.isToday ? 5 : 0)
                .background { if cell.isToday { Capsule().fill(Color.accentColor) } }
            if layout.showsBadges, let month = cell.monthLabel {
                Text(month).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            }
            if layout.showsBadges, let hex = cell.milestoneHex {
                Image(systemName: "flag.fill").font(.system(size: 8))
                    .foregroundStyle(Palette.staticColor(hex: hex, dark: dark)).help("Milestone")
            }
        }
        .lineLimit(1).fixedSize()
    }

    private var titles: some View {
        let split = layout.split(count: cell.items.count)
        let lines = split.hidden > 0 ? 1 : layout.linesPerTitle(count: cell.items.count)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(cell.items.prefix(split.titles)) { item in
                Button { if let url = item.linkURL { open(url) } } label: {
                    HStack(alignment: .top, spacing: 4) {
                        dot(item).padding(.top, 5)
                        Text(item.title).font(.system(size: 11)).lineLimit(lines)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: DayCellLayout.lineHeight, alignment: .top)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(item.title)\nOpen in Google Tasks")
            }
            if split.hidden > 0 {
                Text(split.titles == 0 ? "\(split.hidden) tasks" : "+\(split.hidden) more")
                    .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                    .lineLimit(1).frame(height: DayCellLayout.lineHeight)
            }
        }
    }

    @ViewBuilder
    private func dot(_ item: Item) -> some View {
        let color = Palette.staticColor(
            hex: Palette.hex(for: presentation.index.workstream(for: item)), dark: dark)
        if item.isOverdue(asOf: presentation.today) {
            Circle().strokeBorder(color, lineWidth: 1.3).frame(width: 6, height: 6)
        } else {
            Circle().fill(color).frame(width: 6, height: 6)
        }
    }

    private var dots: some View {
        HStack(spacing: 2.5) {
            ForEach(cell.items.prefix(3)) { dot($0) }
            if cell.items.count > 3 {
                Text("+\(cell.items.count - 3)").font(.system(size: 9)).foregroundStyle(.secondary).fixedSize()
            }
        }
    }

    private var background: Color {
        if let wash { return wash.opacity((dark ? 0.24 : 0.12) * (cell.isPast ? 0.5 : 1)) }
        return Color.primary.opacity(cell.isWeekend ? 0.02 : 0.045)
    }
}
