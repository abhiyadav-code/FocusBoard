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

    public var tasks: Tasks
    public var calendar: CalendarFeed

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

    public init(open: @escaping (URL) -> Void = { _ in },
                connect: @escaping () -> Void = {},
                refresh: @escaping () -> Void = {},
                allowCalendar: @escaping () -> Void = {}) {
        self.open = open
        self.connect = connect
        self.refresh = refresh
        self.allowCalendar = allowCalendar
    }
}

public struct AppBoardView: View {

    let p: FocusPresentation
    let status: BoardStatus
    let actions: BoardActions

    @Environment(\.colorScheme) private var scheme
    @State private var showsOverdue = false

    public init(presentation: FocusPresentation, status: BoardStatus, actions: BoardActions) {
        self.p = presentation
        self.status = status
        self.actions = actions
    }

    private var dark: Bool { scheme == .dark }
    private var tint: Color { Palette.staticColor(hex: p.focusHex, dark: dark) }

    public var body: some View {
        GeometryReader { geo in
            let layout = WindowLayout(width: geo.size.width, height: geo.size.height)
            VStack(alignment: .leading, spacing: 12) {
                header
                if layout.isStacked {
                    priorities(layout)
                    calendar.frame(maxHeight: .infinity)
                    schedule.frame(height: max(170, geo.size.height * 0.28))
                } else {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 14) {
                            priorities(layout)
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
            .padding(.horizontal, 20)
            .padding(.top, 34)      // clears the window buttons
            .padding(.bottom, 12)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .frame(minWidth: WindowLayout.minimumWidth, minHeight: WindowLayout.minimumHeight)
        .background(Color(nsColor: dark ? .windowBackgroundColor : .textBackgroundColor))
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(p.dayKicker)
                    .font(.system(size: 11, weight: .bold)).kerning(0.8)
                    .foregroundStyle(.red)
                Text(p.dayTitle)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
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
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            .buttonStyle(.plain)
            .disabled(p.overdueCount == 0)
            .help(p.overdueCount == 0 ? "" : "Show overdue tasks")
            .popover(isPresented: $showsOverdue, arrowEdge: .bottom) {
                TaskListPopover(title: "\(p.overdueCount) overdue", items: overdue,
                                presentation: p, dark: dark, open: actions.open)
            }
        }
    }

    private var overdue: [Item] {
        p.board.items.filter { $0.isOverdue(asOf: p.today) }
            .sorted { ($0.due ?? p.today, $1.title) > ($1.due ?? p.today, $0.title) }
    }

    @ViewBuilder
    private var focusChip: some View {
        if let workstream = p.focusWorkstream {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(tint)
                    .frame(width: 11, height: 11)
                VStack(alignment: .leading, spacing: 0) {
                    Text(workstream.label).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text("focus of the day").font(.system(size: 10)).opacity(0.8)
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(dark ? 0.22 : 0.12)))
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Left

    private func priorities(_ layout: WindowLayout) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Top 3 today")
            if p.top3.isEmpty {
                Text("Nothing open").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            ForEach(Array(p.top3.enumerated()), id: \.element.id) { pair in
                TaskRow(item: pair.element, rank: pair.offset + 1, lines: layout.priorityLines,
                        presentation: p, dark: dark, open: actions.open)
            }
        }
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Schedule")
            switch status.calendar {
            case .ok:
                AppSchedule(presentation: p, dark: dark, open: actions.open)
            case .notAllowed:
                Text("FocusBoard can't see your calendar yet.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Button("Allow Calendar Access", action: actions.allowCalendar)
            case .noneShown:
                Text("All calendars are hidden. Choose some in Settings (⌘,).")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Right

    private var calendar: some View {
        VStack(alignment: .leading, spacing: 8) {
            AppCalendarGrid(presentation: p, dark: dark, open: actions.open)
            legend
            countdown
        }
    }

    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            legendRow(p.legend, labels: true)
            VStack(alignment: .leading, spacing: 3) {
                legendRow(Array(p.legend.prefix(3)), labels: true)
                legendRow(Array(p.legend.dropFirst(3)), labels: true)
            }
            legendRow(p.legend, labels: false)
        }
    }

    private func legendRow(_ workstreams: [Workstream], labels: Bool) -> some View {
        HStack(spacing: labels ? 14 : 8) {
            ForEach(workstreams) { workstream in
                HStack(spacing: 5) {
                    Circle().fill(Palette.staticColor(hex: Palette.hex(for: workstream), dark: dark))
                        .frame(width: 7, height: 7)
                    if labels {
                        Text(workstream.label).font(.system(size: 11))
                            .foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    }
                }
                .help(workstream.label)
            }
        }
    }

    @ViewBuilder
    private var countdown: some View {
        if let next = p.nextMilestone {
            let color = Palette.staticColor(hex: next.hex, dark: dark)
            let when = next.daysLeft == 0 ? "today"
                : "in \(next.daysLeft) day\(next.daysLeft == 1 ? "" : "s")"
            Button {
                if let url = p.index.milestone(of: next.span)?.linkURL { actions.open(url) }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "flag.fill").font(.system(size: 10))
                    Text("\(next.span.label) · \(p.absoluteDueLabel(next.date)) · \(when) · \(next.openSteps) open")
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(color)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(dark ? 0.2 : 0.1)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Circle().fill(statusColor).frame(width: 7, height: 7)
            Text(statusText).font(.system(size: 11)).foregroundStyle(.secondary)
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
                Button(action: actions.refresh) { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh now").keyboardShortcut("r")
            }
        }
        .controlSize(.small)
        .frame(height: 20)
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
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).kerning(0.7)
            .foregroundStyle(.secondary).lineLimit(1)
    }
}

/// One task. Clicking anywhere on it opens that task in Google Tasks.
struct TaskRow: View {
    let item: Item
    var rank: Int?
    let lines: Int
    let presentation: FocusPresentation
    let dark: Bool
    let open: (URL) -> Void
    @State private var hovering = false

    var body: some View {
        let overdue = item.isOverdue(asOf: presentation.today)
        let color = Palette.staticColor(
            hex: Palette.hex(for: presentation.index.workstream(for: item)), dark: dark)
        Button { if let url = item.linkURL { open(url) } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if let rank {
                    Text("\(rank)").font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(.secondary).frame(width: 9, alignment: .leading)
                }
                Group {
                    if overdue { Circle().strokeBorder(color, lineWidth: 1.5) } else { Circle().fill(color) }
                }
                .frame(width: 8, height: 8)
                Text(item.title).font(.system(size: 13, weight: rank == nil ? .regular : .medium))
                    .lineLimit(lines).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text(presentation.relativeDueLabel(item.due))
                    .font(.system(size: 11, weight: overdue ? .semibold : .regular))
                    .foregroundStyle(overdue ? AnyShapeStyle(color) : AnyShapeStyle(.secondary))
                    .fixedSize()
            }
            .padding(.vertical, 2).padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(hovering ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -4)
        .onHover { hovering = $0 }
        .help("\(item.title)\nOpen in Google Tasks")
    }
}

struct TaskListPopover: View {
    let title: String
    let items: [Item]
    let presentation: FocusPresentation
    let dark: Bool
    let open: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(items) { item in
                        TaskRow(item: item, lines: 2, presentation: presentation, dark: dark, open: open)
                    }
                }
                .padding(.horizontal, 4)
            }
            .frame(height: min(CGFloat(items.count) * 38 + 4, 340))
        }
        .padding(14)
        .frame(width: 380)
    }
}
