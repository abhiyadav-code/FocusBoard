//
//  AppBoardView.swift
//  FocusBoardViews
//
//  The FocusBoard window. Today on the left, a five-week focus calendar on
//  the right, drawn at Mac text sizes and laid out by `WindowLayout`, so a resize adds or removes content instead
//  of scaling or clipping it.
//

import SwiftUI
import FocusBoardKit

/// What the footer and the empty state say about the two live sources.
public struct BoardStatus: Equatable, Sendable {

    public enum Tasks: Equatable, Sendable {
        case needsSetup
        case needsSignIn
        case signingIn
        case syncing(last: Date?)
        case synced(Date)
        case failed(String, last: Date?)
    }

    public enum CalendarFeed: Equatable, Sendable {
        case ok
        case notAllowed
        case noneShown
    }

    /// A short message over the bottom of the window, with one thing to do about it.
    public struct Notice: Equatable, Sendable {
        public var text: String
        public var action: String?
        public init(_ text: String, action: String? = nil) {
            self.text = text
            self.action = action
        }
    }

    public var tasks: Tasks
    public var calendar: CalendarFeed
    /// Ids of tasks just ticked off.
    public var done: Set<String> = []
    public var notice: Notice?

    public init(tasks: Tasks, calendar: CalendarFeed) {
        self.tasks = tasks
        self.calendar = calendar
    }
}

public struct BoardActions {
    public var open: (URL) -> Void
    public var connect: () -> Void
    public var refresh: () -> Void
    public var allowCalendar: () -> Void
    public var showDay: (CalendarDate) -> Void
    public var change: (Item, TaskChange) -> Void
    public var notice: () -> Void
    public var editFocus: (FocusDays, String) -> Void

    public init(open: @escaping (URL) -> Void = { _ in },
                connect: @escaping () -> Void = {},
                refresh: @escaping () -> Void = {},
                allowCalendar: @escaping () -> Void = {},
                showDay: @escaping (CalendarDate) -> Void = { _ in },
                change: @escaping (Item, TaskChange) -> Void = { _, _ in },
                notice: @escaping () -> Void = {},
                editFocus: @escaping (FocusDays, String) -> Void = { _, _ in }) {
        self.open = open
        self.connect = connect
        self.refresh = refresh
        self.allowCalendar = allowCalendar
        self.showDay = showDay
        self.change = change
        self.notice = notice
        self.editFocus = editFocus
    }
}

public struct AppBoardView: View {

    let presentation: FocusPresentation
    let scheduleDay: CalendarDate
    let focusDays: FocusDays
    let status: BoardStatus
    let actions: BoardActions

    public init(presentation: FocusPresentation, scheduleDay: CalendarDate? = nil,
                focusDays: FocusDays = FocusDays(),
                status: BoardStatus, actions: BoardActions) {
        self.presentation = presentation
        self.scheduleDay = scheduleDay ?? presentation.today
        // Before there is a list, the first change starts one from what is shown.
        self.focusDays = focusDays.isInUse ? focusDays : FocusDays(startingFrom: presentation)
        self.status = status
        self.actions = actions
    }

    public var body: some View {
        GeometryReader { geo in
            let layout = WindowLayout(width: geo.size.width, height: geo.size.height)
            BoardContent(p: presentation, day: scheduleDay, status: status, actions: actions,
                         layout: layout, size: geo.size)
                .environment(\.boardScale, layout.scale)
                .environment(\.focusEditing, FocusEditing(days: focusDays, save: actions.editFocus))
                .environment(\.taskActions, TaskActions(done: status.done, change: actions.change, open: actions.open))
        }
        .frame(minWidth: WindowLayout.minimumWidth, minHeight: WindowLayout.minimumHeight)
    }
}

private struct BoardContent: View {

    let p: FocusPresentation
    let day: CalendarDate
    let status: BoardStatus
    let actions: BoardActions
    let layout: WindowLayout
    let size: CGSize

    @Environment(\.boardScale) private var s
    @Environment(\.colorScheme) private var scheme
    @State private var showsOverdue = false
    @State private var showsMilestone = false
    @State private var showsFocus = false
    @State private var showsAreas = false

    private var dark: Bool { scheme == .dark }
    private var tint: Color { Palette.staticColor(hex: p.focusHex, dark: dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12 * s) {
            header
            if layout.isStacked {
                priorities
                calendar.frame(maxHeight: .infinity)
                schedule.frame(height: max(170, size.height * 0.28))
            } else {
                HStack(alignment: .top, spacing: 16 * s) {
                    VStack(alignment: .leading, spacing: 16 * s) {
                        priorities
                        schedule.frame(maxHeight: .infinity)
                    }
                    .frame(width: layout.sidebarWidth)
                    Divider()
                    calendar
                }
                .frame(maxHeight: .infinity)
            }
            footer
        }
        .padding(.horizontal, 20 * s)
        .padding(.top, 34)      // clears the window buttons
        .padding(.bottom, 12 * s)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .overlay(alignment: .bottom) { notice }
        .background(Color(nsColor: dark ? .windowBackgroundColor : .textBackgroundColor))
    }

    @ViewBuilder
    private var notice: some View {
        if let notice = status.notice {
            HStack(spacing: 12 * s) {
                Text(notice.text).font(.system(size: 13 * s, weight: .medium)).lineLimit(1)
                if let action = notice.action {
                    Button(action, action: actions.notice)
                        .buttonStyle(.plain)
                        .font(.system(size: 13 * s, weight: .semibold)).foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 16 * s).padding(.vertical, 9 * s)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
            .frame(maxWidth: min(size.width - 40, 620 * s))
            .padding(.bottom, 18 * s)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12 * s) {
            VStack(alignment: .leading, spacing: 1 * s) {
                Text(p.dayKicker)
                    .font(.system(size: 11 * s, weight: .bold)).kerning(0.8)
                    .foregroundStyle(.red)
                Text(p.dayTitle)
                    .font(.system(size: 26 * s, weight: .bold, design: .rounded))
                    .lineLimit(1)
                summary
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            focusChip
        }
    }

    @ViewBuilder
    private var summary: some View {
        if !p.headerSummary.isEmpty {
            Button { showsOverdue = true } label: {
                Text(p.headerSummary)
                    .font(.system(size: 12 * s)).foregroundStyle(.secondary).lineLimit(1)
            }
            .buttonStyle(.plain)
            .disabled(p.overdueCount == 0)
            .help(p.overdueCount == 0 ? "" : "Show overdue tasks")
            .popover(isPresented: $showsOverdue, arrowEdge: .bottom) {
                TaskListPopover(title: "\(p.overdueCount) overdue", items: overdue,
                                presentation: p, dark: dark)
            }
        }
    }

    private var overdue: [Item] {
        p.board.items.filter { $0.isOverdue(asOf: p.today) }
            .sorted { ($0.due ?? p.today, $1.title) > ($1.due ?? p.today, $0.title) }
    }

    private var focusChip: some View {
        Button { showsFocus = true } label: { focusLabel.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help("Change today's focus")
            .popover(isPresented: $showsFocus, arrowEdge: .bottom) {
                FocusEditor(day: p.today, presentation: p, dark: dark) { showsFocus = false }
            }
    }

    @ViewBuilder
    private var focusLabel: some View {
        if let workstream = p.focusWorkstream {
            HStack(spacing: 8 * s) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(tint)
                    .frame(width: 11 * s, height: 11 * s)
                VStack(alignment: .leading, spacing: 0) {
                    Text(workstream.label).font(.system(size: 14 * s, weight: .semibold)).lineLimit(1)
                    Text("focus of the day").font(.system(size: 10 * s)).opacity(0.8)
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 12 * s).padding(.vertical, 7 * s)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(dark ? 0.22 : 0.12)))
            .accessibilityElement(children: .combine)
        } else {
            Text("Set today's focus").font(.system(size: 12 * s)).foregroundStyle(.secondary)
        }
    }

    // MARK: Left

    private var priorities: some View {
        VStack(alignment: .leading, spacing: 6 * s) {
            SectionLabel("Top 3 today")
            if p.top3.isEmpty {
                Text("Nothing open").font(.system(size: 12 * s)).foregroundStyle(.secondary)
            }
            ForEach(Array(p.top3.enumerated()), id: \.element.id) { pair in
                TaskRow(item: pair.element, rank: pair.offset + 1, lines: layout.priorityLines,
                        presentation: p, dark: dark)
            }
        }
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 6 * s) {
            scheduleHeader
            switch status.calendar {
            case .ok:
                AppSchedule(presentation: p, day: day, dark: dark, open: actions.open)
            case .notAllowed:
                Text("FocusBoard can't see your calendar yet.")
                    .font(.system(size: 12 * s)).foregroundStyle(.secondary)
                Button("Allow Calendar Access", action: actions.allowCalendar)
            case .noneShown:
                Text("All calendars are hidden. Choose some in Settings (⌘,).")
                    .font(.system(size: 12 * s)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    /// "Schedule" today, the day's name otherwise, with arrows to step.
    private var scheduleHeader: some View {
        let away = day != p.today
        return HStack(spacing: 4 * s) {
            if away {
                Text(day.date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .font(.system(size: 13 * s, weight: .semibold)).lineLimit(1)
            } else {
                SectionLabel("Schedule")
            }
            Spacer(minLength: 4)
            if away {
                Button("Today") { actions.showDay(p.today) }
                    .font(.system(size: 11 * s, weight: .medium)).help("Back to today (⌘T)")
                    .keyboardShortcut("t")
            }
            step(-1, "chevron.left", "Previous day (⌘←)", .leftArrow)
            step(1, "chevron.right", "Next day (⌘→)", .rightArrow)
        }
        .buttonStyle(.borderless)
        .frame(height: 18 * s)
    }

    private func step(_ days: Int, _ symbol: String, _ help: String, _ key: KeyEquivalent) -> some View {
        Button { actions.showDay(day.adding(days: days)) } label: {
            Image(systemName: symbol).font(.system(size: 11 * s, weight: .semibold))
                .frame(width: 20 * s, height: 18 * s).contentShape(Rectangle())
        }
        .help(help).keyboardShortcut(key)
    }

    // MARK: Right

    private var calendar: some View {
        VStack(alignment: .leading, spacing: 8 * s) {
            AppCalendarGrid(presentation: p, scheduleDay: day, dark: dark, showDay: actions.showDay)
            legend
            countdown
        }
    }

    private var legend: some View {
        let half = (p.legend.count + 1) / 2
        return Button { showsAreas = true } label: {
            ViewThatFits(in: .horizontal) {
                legendRow(p.legend, labels: true)
                VStack(alignment: .leading, spacing: 3 * s) {
                    legendRow(Array(p.legend.prefix(half)), labels: true, edit: false)
                    legendRow(Array(p.legend.dropFirst(half)), labels: true)
                }
                legendRow(p.legend, labels: false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Edit focus areas")
        .popover(isPresented: $showsAreas, arrowEdge: .top) {
            AreasEditor(presentation: p, dark: dark)
        }
    }

    private func legendRow(_ workstreams: [Workstream], labels: Bool, edit: Bool = true) -> some View {
        HStack(spacing: labels ? 14 : 8) {
            ForEach(workstreams) { workstream in
                HStack(spacing: 5 * s) {
                    Circle().fill(Palette.staticColor(hex: Palette.hex(for: workstream), dark: dark))
                        .frame(width: 7 * s, height: 7 * s)
                    if labels {
                        Text(workstream.label).font(.system(size: 11 * s))
                            .foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    }
                }
            }
            if edit {
                Image(systemName: "pencil").font(.system(size: 11 * s)).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var countdown: some View {
        if let next = p.nextMilestone {
            let color = Palette.staticColor(hex: next.hex, dark: dark)
            let when = next.daysLeft == 0 ? "today"
                : "in \(next.daysLeft) day\(next.daysLeft == 1 ? "" : "s")"
            let task = p.index.milestone(of: next.span)
            Button { showsMilestone = true } label: {
                HStack(spacing: 7 * s) {
                    Image(systemName: "flag.fill").font(.system(size: 10 * s))
                    Text("\(next.span.label) · \(p.absoluteDueLabel(next.date)) · \(when)\(next.openSteps > 0 ? " · \(next.openSteps) open" : "")")
                        .font(.system(size: 12 * s, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(color)
                .padding(.horizontal, 10 * s).padding(.vertical, 6 * s)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(dark ? 0.2 : 0.1)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showsMilestone, arrowEdge: .top) {
                if let task {
                    TaskCard(item: task, presentation: p, dark: dark) { showsMilestone = false }
                } else {
                    FocusEditor(day: max(next.span.start, p.today), presentation: p, dark: dark) { showsMilestone = false }
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8 * s) {
            Circle().fill(statusColor).frame(width: 7 * s, height: 7 * s)
            Text(statusText).font(.system(size: 11 * s)).foregroundStyle(.secondary)
                .lineLimit(1).help(statusText)
            Spacer(minLength: 8)
            switch status.tasks {
            case .needsSignIn:
                Button("Connect Google Tasks", action: actions.connect).buttonStyle(.borderedProminent)
            case .failed:
                Button("Reconnect", action: actions.connect)
                Button("Retry", action: actions.refresh)
            case .needsSetup, .signingIn:
                EmptyView()
            case .syncing, .synced:
                Button(action: actions.refresh) { Image(systemName: "arrow.clockwise").font(.system(size: 12 * s)) }
                    .buttonStyle(.borderless).help("Refresh now").keyboardShortcut("r")
            }
        }
        .controlSize(.small)
        .frame(height: 20 * s)
    }

    private var statusColor: Color {
        switch status.tasks {
        case .synced, .syncing: return .green
        case .signingIn: return .yellow
        case .needsSetup, .needsSignIn: return .orange
        case .failed: return .red
        }
    }

    private var statusText: String {
        func stamp(_ date: Date?) -> String {
            guard let date else { return "" }
            let day = Calendar.current.isDateInToday(date)
            return date.formatted(date: day ? .omitted : .abbreviated, time: .shortened)
        }
        switch status.tasks {
        case .needsSetup: return "Google Tasks isn't set up on this Mac"
        case .needsSignIn:
            return p.board.generatedAt.map { "Google Tasks as of \(stamp($0)). Connect to keep it live" }
                ?? "Connect Google Tasks to see your board"
        case .signingIn: return "Finish signing in to Google in your browser…"
        case .syncing(let last): return last == nil ? "Syncing Google Tasks…" : "Google Tasks · synced \(stamp(last))"
        case .synced(let date): return "Google Tasks · synced \(stamp(date))"
        case .failed(let reason, let last):
            return last == nil ? reason : "\(reason) Showing tasks from \(stamp(last))"
        }
    }
}

// MARK: - Shared pieces

struct SectionLabel: View {
    let text: String
    @Environment(\.boardScale) private var s
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10 * s, weight: .semibold)).kerning(0.7)
            .foregroundStyle(.secondary).lineLimit(1)
    }
}

/// One task. Its dot ticks it off; clicking anywhere else shows its card.
struct TaskRow: View {
    let item: Item
    var rank: Int?
    let lines: Int
    let presentation: FocusPresentation
    let dark: Bool
    /// Shows the card somewhere else, for a row that is already in a popover.
    var select: (() -> Void)?
    @Environment(\.boardScale) private var s
    @Environment(\.taskActions) private var actions
    @State private var hovering = false
    @State private var showsCard = false

    var body: some View {
        let overdue = item.isOverdue(asOf: presentation.today)
        let done = actions.done.contains(item.id)
        let color = Palette.staticColor(
            hex: Palette.hex(for: presentation.index.workstream(for: item)), dark: dark)
        HStack(alignment: .firstTextBaseline, spacing: 8 * s) {
            if let rank {
                Text("\(rank)").font(.system(size: 11 * s, weight: .bold).monospacedDigit())
                    .foregroundStyle(.secondary).frame(width: 9 * s, alignment: .leading)
            }
            TaskMark(item: item, color: color, overdue: overdue, size: 8 * s, rowHovering: hovering)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 0.5 * s }
            Button { if let select { select() } else { showsCard = true } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8 * s) {
                    Text(item.title).font(.system(size: 13 * s, weight: rank == nil ? .regular : .medium))
                        .strikethrough(done).foregroundStyle(done ? .secondary : .primary)
                        .lineLimit(lines).multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Text(presentation.relativeDueLabel(item.due))
                        .font(.system(size: 11 * s, weight: overdue ? .semibold : .regular))
                        .foregroundStyle(overdue ? AnyShapeStyle(color) : AnyShapeStyle(.secondary))
                        .fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.title)
            .popover(isPresented: $showsCard, arrowEdge: .trailing) {
                TaskCard(item: item, presentation: presentation, dark: dark) { showsCard = false }
            }
        }
        .padding(.vertical, 3 * s).padding(.horizontal, 6 * s)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovering ? 0.06 : 0)))
        .padding(.horizontal, -6 * s)
        .onHover { hovering = $0 }
    }
}

/// Several tasks. Choosing one shows its card in the same popover.
struct TaskListPopover: View {
    let title: String
    let items: [Item]
    let presentation: FocusPresentation
    let dark: Bool
    @Environment(\.boardScale) private var s
    @State private var selected: String?

    var body: some View {
        if let item = items.first(where: { $0.id == selected }) {
            TaskCard(item: item, presentation: presentation, dark: dark, back: title) { selected = nil }
        } else {
            list
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8 * s) {
            Text(title).font(.system(size: 13 * s, weight: .semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 4 * s) {
                    ForEach(items) { item in
                        TaskRow(item: item, lines: 2, presentation: presentation, dark: dark,
                                select: { selected = item.id })
                    }
                }
                .padding(.horizontal, 6 * s)
            }
            .frame(height: min(CGFloat(items.count) * 42 * s + 4, 380 * s))
        }
        .padding(16 * s)
        .frame(width: 400 * s)
    }
}
