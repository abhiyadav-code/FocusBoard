//
//  FocusEditor.swift
//  FocusBoardViews
//
//  Change what a day is for: the focus's name, area and dates, or a different
//  focus for that one day. Opens from the coloured band in the calendar.
//

import SwiftUI
import FocusBoardKit

public struct FocusEditor: View {

    /// The day that was clicked.
    let day: CalendarDate
    let presentation: FocusPresentation
    let dark: Bool
    let close: () -> Void

    @Environment(\.boardScale) private var s
    @Environment(\.focusEditing) private var editing
    /// Nil while adding a new focus.
    @State private var focus: Span?
    @State private var name: String
    @State private var area: String
    @State private var from: Date
    @State private var to: Date
    @State private var picking: Picking?

    private enum Picking { case first, last }

    public init(day: CalendarDate, presentation: FocusPresentation, dark: Bool, close: @escaping () -> Void) {
        self.day = day
        self.presentation = presentation
        self.dark = dark
        self.close = close
        let focus = presentation.focus(on: day)
        let shown = focus.map { presentation.days(showing: $0.id) } ?? []
        // Past the last day in view, the focus's own end is the honest one.
        let last = shown.last.map { shown in
            shown.adding(days: 3) >= presentation.cells.last!.date ? max(shown, focus!.end) : shown
        }
        _focus = State(initialValue: focus)
        _name = State(initialValue: focus?.label ?? "")
        _area = State(initialValue: focus?.workstreamId ?? presentation.board.workstreams.first?.id ?? "")
        // What is behind you is settled, so an edit starts today at the earliest.
        let first = day < presentation.today ? shown.first : shown.first { $0 >= presentation.today }
        _from = State(initialValue: (first ?? day).date())
        _to = State(initialValue: (last ?? day).date())
    }

    private var start: CalendarDate { CalendarDate(date: from, calendar: .current) }
    private var end: CalendarDate { max(CalendarDate(date: to, calendar: .current), start) }
    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14 * s) {
            Text(focus == nil ? "New focus" : "Edit focus").font(.system(size: 15 * s, weight: .semibold))
            field("Name") {
                TextField("What these days are for", text: $name)
                    .boardField(s)
                    .onSubmit(save)
            }
            field("Focus area") {
                FlowLayout(spacing: 6 * s) {
                    ForEach(presentation.board.workstreams) { areaChip($0) }
                }
            }
            field("Days") {
                HStack(spacing: 8 * s) {
                    dateChip(start, .first)
                    Text("to")
                    dateChip(end, .last)
                    Text(length).fixedSize()
                }
                .font(.system(size: 12 * s)).foregroundStyle(.secondary)
                if let picking {
                    DatePicker(picking == .first ? "First day" : "Last day",
                               selection: picking == .first ? $from : $to, displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden()
                }
            }
            HStack(spacing: 10 * s) {
                Button(action: save) { filled("Save") }
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.isEmpty || area.isEmpty).opacity(title.isEmpty || area.isEmpty ? 0.45 : 1)
                Spacer(minLength: 4)
                if let focus {
                    Button("Remove") {
                        finish("Removed: \(focus.label)") {
                            $0.clear(presentation.days(showing: focus.id), today: presentation.today)
                        }
                    }
                    .foregroundStyle(.red)
                    .help("Its days will have no focus")
                }
            }
            .buttonStyle(.plain).font(.system(size: 12 * s, weight: .medium))
            Divider()
            oneDay
        }
        .padding(16 * s)
        .frame(width: 370 * s, alignment: .leading)
    }

    private func field(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6 * s) {
            Text(label).font(.system(size: 11 * s, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private var length: String {
        let workdays = start.through(end).filter { !$0.isWeekend }.count
        return workdays == 0 ? "weekend" : workdays == 1 ? "1 workday" : "\(workdays) workdays"
    }

    private func dateChip(_ date: CalendarDate, _ which: Picking) -> some View {
        Button { picking = picking == which ? nil : which } label: {
            Text(date.date().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                .foregroundStyle(.primary).boardChip(s, on: picking == which)
        }
        .buttonStyle(.plain)
        .help(which == .first ? "Change the first day" : "Change the last day")
    }

    private func areaChip(_ workstream: Workstream) -> some View {
        let color = Palette.staticColor(hex: Palette.hex(for: workstream), dark: dark)
        let on = area == workstream.id
        return Button { area = workstream.id } label: {
            HStack(spacing: 6 * s) {
                Circle().fill(color).frame(width: 8 * s, height: 8 * s)
                Text(workstream.label).font(.system(size: 12 * s, weight: on ? .semibold : .regular)).lineLimit(1)
            }
            .padding(.horizontal, 9 * s).padding(.vertical, 5 * s)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(on ? color.opacity(dark ? 0.32 : 0.18) : Color.primary.opacity(dark ? 0.12 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(on ? color : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func filled(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5 * s, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 16 * s).padding(.vertical, 6 * s)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor))
            .contentShape(Rectangle())
    }

    // MARK: Just this day

    private var oneDay: some View {
        let date = day.date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        return VStack(alignment: .leading, spacing: 6 * s) {
            Text("Or change only \(date)").font(.system(size: 11 * s, weight: .semibold)).foregroundStyle(.secondary)
            Menu {
                ForEach(presentation.currentFocuses.filter { $0.id != focus?.id }) { other in
                    Button(other.label) {
                        finish("\(date): \(other.label)") { $0.set(other.label, area: areaName(other.workstreamId), on: day) }
                    }
                }
                Divider()
                Button("No focus") { finish("\(date) has no focus") { $0.set(nil, on: day) } }
                if focus != nil {
                    Button("New focus…") { startNew() }
                }
            } label: {
                HStack(spacing: 5 * s) {
                    Text("Choose another focus")
                    Image(systemName: "chevron.down").font(.system(size: 9 * s, weight: .semibold))
                }
                .boardChip(s)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
    }

    private func startNew() {
        focus = nil
        name = ""
        from = day.date()
        to = day.date()
        picking = nil
    }

    // MARK: Saving

    private func save() {
        guard !title.isEmpty, !area.isEmpty else { return }
        // Days another focus already holds in the middle of this one stay with it.
        var keeping: Set<CalendarDate> = []
        let shown = focus.map { presentation.days(showing: $0.id) } ?? []
        if let first = shown.first, let last = shown.last {
            keeping = Set(first.through(last)).subtracting(shown).filter { presentation.focus(on: $0) != nil }
        }
        finish("Focus saved: \(title)") {
            $0.save(title, area: areaName(area), from: start, to: end, replacing: shown, keeping: keeping,
                    today: presentation.today)
        }
    }

    private func areaName(_ id: String) -> String { presentation.index.workstream(id)?.label ?? "" }

    private func finish(_ message: String, _ change: (inout FocusDays) -> Void) {
        editing.change(message, change)
        close()
    }
}

/// Rows of views that wrap like words.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(subviews, width: bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                       proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += row + spacing
                row = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + row))
    }
}
