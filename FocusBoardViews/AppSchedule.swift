//
//  AppSchedule.swift
//  FocusBoardViews
//
//  One day's timeline, today unless another day was chosen. Hours stretch a
//  little to fill a tall window; past that the rest scrolls. Today opens just
//  before now, another day just before its first event.
//

import SwiftUI
import FocusBoardKit

struct AppSchedule: View {

    let presentation: FocusPresentation
    let day: CalendarDate
    let dark: Bool
    let open: (URL) -> Void

    @Environment(\.boardScale) private var s

    private var gutter: CGFloat { 44 * s }
    private var isToday: Bool { day == presentation.today }
    private var entries: [ScheduleEntry] { presentation.schedule(on: day) }

    private func hourHeight(in height: CGFloat) -> CGFloat {
        let fill = (height - 16 * s) / CGFloat(max(hours.count - 1, 1))
        // Slightly tighter hours are worth it when the whole day then fits.
        return fill >= 40 * s ? min(fill, 72 * s) : 48 * s
    }

    private var hours: ClosedRange<Int> {
        let entries = self.entries
        let now = isToday ? presentation.clock.hour : 12
        let first = min(7, entries.map(\.range.start.hour).min() ?? 7, now)
        let last = max(20, entries.map { ($0.range.end.minutes + 59) / 60 }.max() ?? 20, now + 1)
        return first...min(last, 24)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * s) {
            allDay
            GeometryReader { geo in timeline(hourHeight(in: geo.size.height)) }
        }
    }

    /// Birthdays, school days and trips, which have no hour to sit at. Two
    /// rows, so a busy day cannot push the timeline out of the window.
    @ViewBuilder
    private var allDay: some View {
        let entries = presentation.allDay(on: day)
        ForEach(entries.prefix(entries.count > 2 ? 1 : 2)) { entry in
            let color = Palette.staticColor(hex: entry.colorHex ?? Palette.fallbackHex, dark: dark)
            Button { if let url = presentation.linkURL(for: entry) { open(url) } } label: {
                HStack(spacing: 6 * s) {
                    Circle().fill(color).frame(width: 7 * s, height: 7 * s)
                    Text(entry.title).font(.system(size: 12 * s, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("all day").font(.system(size: 10.5 * s)).foregroundStyle(.secondary).fixedSize()
                }
                .padding(.horizontal, 7 * s).padding(.vertical, 3 * s)
                .background(RoundedRectangle(cornerRadius: 5).fill(color.opacity(dark ? 0.26 : 0.14)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help([entry.title, entry.calendarTitle].compactMap { $0 }.joined(separator: "\n"))
        }
        if entries.count > 2 {
            Text("+\(entries.count - 1) more all day").font(.system(size: 11 * s)).foregroundStyle(.secondary)
                .help(entries.dropFirst().map(\.title).joined(separator: "\n"))
        }
    }

    private func timeline(_ hourHeight: CGFloat) -> some View {
        let hours = self.hours
        return ScrollViewReader { proxy in
            ScrollView {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        ForEach(PlacedEntry.place(entries)) { placed in
                            block(placed, first: hours.lowerBound, width: geo.size.width - gutter, hourHeight: hourHeight)
                        }
                        if isToday {
                            nowLine.offset(y: y(presentation.clock.minutes, first: hours.lowerBound, hourHeight) - 4 * s)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .padding(.vertical, 8 * s)
                .background(alignment: .topLeading) { grid(hours, hourHeight) }
                .frame(height: CGFloat(hours.count - 1) * hourHeight + 16 * s)
            }
            .scrollIndicators(.never)
            .onAppear { scroll(proxy) }
            .onChange(of: presentation.clock.hour) { _, _ in scroll(proxy) }
            .onChange(of: day) { _, _ in scroll(proxy) }
        }
        .overlay(alignment: .top) {
            if entries.isEmpty {
                Text(isToday ? "Nothing scheduled today" : "Nothing scheduled").font(.system(size: 12 * s)).foregroundStyle(.secondary)
                    .padding(.horizontal, 10 * s).padding(.vertical, 4 * s)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 8 * s)
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        let hour = isToday ? presentation.clock.hour : entries.first?.range.start.hour ?? 9
        proxy.scrollTo(max(hours.lowerBound, hour - 1), anchor: .top)
    }

    private func y(_ minutes: Int, first: Int, _ hourHeight: CGFloat) -> CGFloat {
        CGFloat(minutes - first * 60) / 60 * hourHeight
    }

    private func grid(_ hours: ClosedRange<Int>, _ hourHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(hours, id: \.self) { hour in
                HStack(spacing: 6 * s) {
                    Text(label(hour)).font(.system(size: 10 * s).monospacedDigit())
                        .foregroundStyle(.secondary).frame(width: gutter - 8, alignment: .trailing)
                    Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1)
                }
                .frame(height: 16 * s)
                .frame(height: hour == hours.upperBound ? 16 * s : hourHeight, alignment: .top)
                .id(hour)
            }
        }
    }

    private func label(_ hour: Int) -> String {
        switch hour {
        case 0, 24: return "12 AM"
        case 12: return "Noon"
        default: return hour > 12 ? "\(hour - 12) PM" : "\(hour) AM"
        }
    }

    private func block(_ placed: PlacedEntry, first: Int, width: CGFloat, hourHeight: CGFloat) -> some View {
        let entry = placed.entry
        let planned = entry.kind == .focus || entry.kind == .hold
        // Work meetings stay neutral. A planned block or a personal event has a colour.
        let tintHex = planned ? presentation.hex(for: entry) : entry.colorHex
        let color = tintHex.map { Palette.staticColor(hex: $0, dark: dark) } ?? Color.secondary
        let height = max(CGFloat(entry.range.durationMinutes) / 60 * hourHeight - 2, 17 * s)
        let column = max(width / CGFloat(placed.columnCount), 1)
        return Button {
            if let url = presentation.linkURL(for: entry) ?? URL(string: "ical://") { open(url) }
        } label: {
            HStack(alignment: .top, spacing: 6 * s) {
                RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3 * s)
                VStack(alignment: .leading, spacing: 1 * s) {
                    Text(planned ? "✦ \(entry.title)" : entry.title)
                        .font(.system(size: 12 * s, weight: .semibold))
                        .lineLimit(height >= 62 * s ? 2 : 1)
                    if height >= 34 * s {
                        Text("\(time(entry.range.start)) – \(time(entry.range.end))")
                            .font(.system(size: 10.5 * s)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, height < 24 * s ? 0 : 3 * s).padding(.leading, 3 * s)
            .frame(width: column - 2, height: height, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(tintHex != nil ? color.opacity(dark ? 0.28 : 0.15) : Color.primary.opacity(dark ? 0.16 : 0.08)))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help([entry.title, "\(time(entry.range.start)) – \(time(entry.range.end))", entry.calendarTitle]
            .compactMap { $0 }.joined(separator: "\n"))
        .offset(x: gutter + CGFloat(placed.column) * column,
                y: y(entry.range.start.minutes, first: first, hourHeight) + 1)
    }

    private func time(_ clock: ClockTime) -> String {
        let hour = clock.hour % 12 == 0 ? 12 : clock.hour % 12
        let minutes = clock.minutes % 60
        return "\(hour)\(minutes == 0 ? "" : String(format: ":%02d", minutes)) \(clock.hour % 24 < 12 ? "AM" : "PM")"
    }

    private var nowLine: some View {
        HStack(spacing: 0) {
            Circle().fill(.red).frame(width: 8 * s, height: 8 * s)
            Rectangle().fill(.red).frame(height: 1.5)
        }
        .padding(.leading, gutter - 4)
        .allowsHitTesting(false)
    }
}
