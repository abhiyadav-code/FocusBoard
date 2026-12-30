//
//  TaskCard.swift
//  FocusBoardViews
//
//  Everything about one task, beside where it was clicked: its notes and links,
//  marking it done, and moving its date. Anything more is a click away in
//  Google Tasks.
//

import SwiftUI
import FocusBoardKit

public struct TaskCard: View {

    let item: Item
    let presentation: FocusPresentation
    let dark: Bool
    /// Name of the list this card was opened from.
    let back: String?
    let close: () -> Void

    @Environment(\.boardScale) private var s
    @Environment(\.taskActions) private var actions
    @State private var picksDate = false
    @State private var picked: Date

    public init(item: Item, presentation: FocusPresentation, dark: Bool, back: String? = nil,
                close: @escaping () -> Void) {
        self.item = item
        self.presentation = presentation
        self.dark = dark
        self.back = back
        self.close = close
        _picked = State(initialValue: max(item.due ?? presentation.today, presentation.today).date())
    }

    private var today: CalendarDate { presentation.today }
    private var workstream: Workstream? { presentation.index.workstream(for: item) }
    private var color: Color { Palette.staticColor(hex: Palette.hex(for: workstream), dark: dark) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12 * s) {
            if let back {
                Button(action: close) {
                    Label(back, systemImage: "chevron.left").font(.system(size: 11.5 * s, weight: .medium))
                }
                .buttonStyle(.borderless)
            }
            heading
            notes
            links
            if item.googleTaskId != nil {
                Divider()
                move
                Divider()
            }
            footer
        }
        .padding(16 * s)
        .frame(width: 360 * s, alignment: .leading)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 5 * s) {
            if let workstream {
                HStack(spacing: 6 * s) {
                    Circle().fill(color).frame(width: 8 * s, height: 8 * s)
                    Text(workstream.label).font(.system(size: 11.5 * s, weight: .semibold)).foregroundStyle(color)
                }
            }
            Text(item.title).font(.system(size: 15 * s, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Text(dueText).font(.system(size: 12 * s, weight: item.isOverdue(asOf: today) ? .semibold : .regular))
                .foregroundStyle(item.isOverdue(asOf: today) ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        }
    }

    private var dueText: String {
        guard let due = item.due else { return "No due date" }
        let days = today.days(to: due)
        let distance: String
        switch days {
        case 0: distance = "today"
        case 1: distance = "tomorrow"
        case 2...: distance = "in \(days) days"
        case -1: distance = "1 day late"
        default: distance = "\(-days) days late"
        }
        return "Due \(name(due)) · \(distance)"
    }

    private func name(_ day: CalendarDate) -> String {
        day.date().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    // MARK: Notes

    @ViewBuilder
    private var notes: some View {
        if let note = item.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            let text = Text(Self.linked(note)).font(.system(size: 12.5 * s)).lineSpacing(3 * s)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if note.count > 700 {
                ScrollView { text }.frame(height: 240 * s)
            } else {
                text.fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("No notes").font(.system(size: 12.5 * s)).foregroundStyle(.tertiary)
        }
    }

    static func linked(_ note: String) -> AttributedString {
        var out = AttributedString()
        var from = note.startIndex
        for link in Item.webLinks(in: note) {
            out += AttributedString(String(note[from..<link.range.lowerBound]))
            // The full address of a long link is in its button and says nothing here.
            let written = String(note[link.range])
            var piece = AttributedString(written.count > 48 ? label(link.url) : written)
            piece.link = link.url
            out += piece
            from = link.range.upperBound
        }
        return out + AttributedString(String(note[from...]))
    }

    @ViewBuilder
    private var links: some View {
        let urls = item.noteLinks
        if !urls.isEmpty {
            VStack(alignment: .leading, spacing: 5 * s) {
                ForEach(urls.prefix(5), id: \.self) { url in
                    Button { actions.open(url) } label: {
                        HStack(spacing: 8 * s) {
                            Image(systemName: "link").font(.system(size: 11 * s, weight: .semibold))
                            Text(Self.label(url)).font(.system(size: 12 * s, weight: .medium))
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.right").font(.system(size: 9.5 * s, weight: .semibold))
                                .opacity(0.7)
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10 * s).padding(.vertical, 7 * s)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.accentColor.opacity(dark ? 0.2 : 0.09)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(url.absoluteString)
                }
            }
        }
    }

    /// The site and the end of the address, which is where a document's name is.
    static func label(_ url: URL) -> String {
        let host = (url.host() ?? url.absoluteString).replacingOccurrences(of: "www.", with: "")
        let last = url.pathComponents.last { $0 != "/" }
        return last.map { "\(host) · \($0)" } ?? host
    }

    // MARK: Moving the date

    /// Up to three likely days, none of them the day it is already on.
    private var choices: [(label: String, day: CalendarDate)] {
        let weekday = Calendar.current.component(.weekday, from: today.date())     // Sunday is 1
        let monday = today.adding(days: (9 - weekday - 1) % 7 + 1)
        let all = [("Today", today), ("Tomorrow", today.adding(days: 1)), ("Next Mon", monday)]
        var seen: Set<CalendarDate> = item.due.map { [$0] } ?? []
        return all.filter { seen.insert($0.1).inserted }.map { (label: $0.0, day: $0.1) }
    }

    private var move: some View {
        VStack(alignment: .leading, spacing: 8 * s) {
            Text("Move to").font(.system(size: 11 * s, weight: .semibold)).foregroundStyle(.secondary)
            HStack(spacing: 6 * s) {
                ForEach(choices, id: \.label) { choice in
                    Button { reschedule(choice.day) } label: { chip(choice.label) }
                        .help(name(choice.day))
                }
                Button { picksDate.toggle() } label: { chip("Pick…", symbol: "calendar") }
            }
            .buttonStyle(.plain)
            if picksDate {
                DatePicker("New date", selection: $picked, displayedComponents: .date)
                    .datePickerStyle(.graphical).labelsHidden()
                Button("Move to \(name(CalendarDate(date: picked, calendar: .current)))") {
                    reschedule(CalendarDate(date: picked, calendar: .current))
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func chip(_ text: String, symbol: String? = nil) -> some View {
        HStack(spacing: 4 * s) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.system(size: 12 * s, weight: .medium)).lineLimit(1).fixedSize()
        .padding(.horizontal, 10 * s).padding(.vertical, 5 * s)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(dark ? 0.14 : 0.07)))
        .contentShape(Rectangle())
    }

    private func reschedule(_ day: CalendarDate) {
        actions.change(item, .due(day))
        close()
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8 * s) {
            if item.googleTaskId != nil {
                Button {
                    actions.change(item, .completed(true))
                    close()
                } label: {
                    Label("Mark as done", systemImage: "checkmark").font(.system(size: 12.5 * s, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12 * s).padding(.vertical, 6 * s)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor))
                        .contentShape(Rectangle())
                }
            }
            Spacer(minLength: 4)
            if let url = item.linkURL {
                Button { actions.open(url); close() } label: {
                    HStack(spacing: 4 * s) {
                        Text("Open in Google Tasks")
                        Image(systemName: "arrow.up.right").font(.system(size: 9.5 * s, weight: .semibold))
                    }
                    .font(.system(size: 12 * s, weight: .medium)).foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
            }
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// Draws a view at the size it has in a window of this scale.
    public func boardScale(_ scale: CGFloat) -> some View { environment(\.boardScale, scale) }
}
