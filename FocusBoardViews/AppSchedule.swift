//
//  AppSchedule.swift
//  FocusBoardViews
//
//  Today's timeline. An hour is always the same height, as in Calendar: a taller
//  window shows more of the day, and the rest scrolls. Opens just before now.
//

import SwiftUI
import FocusBoardKit

struct AppSchedule: View {

    let presentation: FocusPresentation
    let dark: Bool
    let open: (URL) -> Void

    private let hourHeight: CGFloat = 48
    private let gutter: CGFloat = 44

    private var hours: ClosedRange<Int> {
        let entries = presentation.todaySchedule
        let first = min(7, entries.map(\.range.start.hour).min() ?? 7, presentation.clock.hour)
        let last = max(20, entries.map { ($0.range.end.minutes + 59) / 60 }.max() ?? 20,
                       presentation.clock.hour + 1)
        return first...min(last, 24)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            allDay
            timeline
        }
    }

    /// Birthdays, school days and trips, which have no hour to sit at. Two
    /// rows, so a busy day cannot push the timeline out of the window.
    @ViewBuilder
    private var allDay: some View {
        let entries = presentation.allDayToday
        ForEach(entries.prefix(entries.count > 2 ? 1 : 2)) { entry in
            let color = Palette.staticColor(hex: entry.colorHex ?? Palette.fallbackHex, dark: dark)
            Button { if let url = presentation.linkURL(for: entry) { open(url) } } label: {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(entry.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("all day").font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize()
                }
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(color.opacity(dark ? 0.26 : 0.14)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help([entry.title, entry.calendarTitle].compactMap { $0 }.joined(separator: "\n"))
        }
        if entries.count > 2 {
            Text("+\(entries.count - 1) more all day").font(.system(size: 11)).foregroundStyle(.secondary)
                .help(entries.dropFirst().map(\.title).joined(separator: "\n"))
        }
    }

    private var timeline: some View {
        let hours = self.hours
        return ScrollViewReader { proxy in
            ScrollView {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        ForEach(PlacedEntry.place(presentation.todaySchedule)) { placed in
                            block(placed, first: hours.lowerBound, width: geo.size.width - gutter)
                        }
                        nowLine.offset(y: y(presentation.clock.minutes, first: hours.lowerBound) - 4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .padding(.vertical, 8)
                .background(alignment: .topLeading) { grid(hours) }
                .frame(height: CGFloat(hours.count - 1) * hourHeight + 16)
            }
            .scrollIndicators(.never)
            .onAppear { scroll(proxy) }
            .onChange(of: presentation.clock.hour) { _, _ in scroll(proxy) }
        }
        .overlay(alignment: .top) {
            if presentation.todaySchedule.isEmpty {
                Text("Nothing scheduled today").font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 8)
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        proxy.scrollTo(max(hours.lowerBound, presentation.clock.hour - 1), anchor: .top)
    }

    private func y(_ minutes: Int, first: Int) -> CGFloat {
        CGFloat(minutes - first * 60) / 60 * hourHeight
    }

    private func grid(_ hours: ClosedRange<Int>) -> some View {
        VStack(spacing: 0) {
            ForEach(hours, id: \.self) { hour in
                HStack(spacing: 6) {
                    Text(label(hour)).font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary).frame(width: gutter - 8, alignment: .trailing)
                    Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1)
                }
                .frame(height: 16)
                .frame(height: hour == hours.upperBound ? 16 : hourHeight, alignment: .top)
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

    private func block(_ placed: PlacedEntry, first: Int, width: CGFloat) -> some View {
        let entry = placed.entry
        let planned = entry.kind == .focus || entry.kind == .hold
        // Work meetings stay neutral. A planned block or a personal event has a colour.
        let tintHex = planned ? presentation.hex(for: entry) : entry.colorHex
        let color = tintHex.map { Palette.staticColor(hex: $0, dark: dark) } ?? Color.secondary
        let height = max(CGFloat(entry.range.durationMinutes) / 60 * hourHeight - 2, 17)
        let column = max(width / CGFloat(placed.columnCount), 1)
        return Button {
            if let url = presentation.linkURL(for: entry) ?? URL(string: "ical://") { open(url) }
        } label: {
            HStack(alignment: .top, spacing: 6) {
                RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(planned ? "✦ \(entry.title)" : entry.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(height >= 62 ? 2 : 1)
                    if height >= 34 {
                        Text("\(time(entry.range.start)) – \(time(entry.range.end))")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, height < 24 ? 0 : 3).padding(.leading, 3)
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
                y: y(entry.range.start.minutes, first: first) + 1)
    }

    private func time(_ clock: ClockTime) -> String {
        let hour = clock.hour % 12 == 0 ? 12 : clock.hour % 12
        let minutes = clock.minutes % 60
        return "\(hour)\(minutes == 0 ? "" : String(format: ":%02d", minutes)) \(clock.hour % 24 < 12 ? "AM" : "PM")"
    }

    private var nowLine: some View {
        HStack(spacing: 0) {
            Circle().fill(.red).frame(width: 8, height: 8)
            Rectangle().fill(.red).frame(height: 1.5)
        }
        .padding(.leading, gutter - 4)
        .allowsHitTesting(false)
    }
}
