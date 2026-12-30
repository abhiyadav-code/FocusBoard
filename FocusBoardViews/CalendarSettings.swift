//
//  CalendarSettings.swift
//  FocusBoardViews
//
//  The Settings window (⌘,): every calendar on this Mac by account. Untick one
//  to hide it. Changes apply to the open board at once.
//

import SwiftUI
import FocusBoardKit

public struct CalendarSettings: View {

    let calendars: [CalendarChoice]
    let allowed: Bool
    let allow: () -> Void
    let set: (String, Bool) -> Void

    @Environment(\.colorScheme) private var scheme

    public init(calendars: [CalendarChoice], allowed: Bool,
                allow: @escaping () -> Void, set: @escaping (String, Bool) -> Void) {
        self.calendars = calendars
        self.allowed = allowed
        self.allow = allow
        self.set = set
    }

    public var body: some View {
        Form {
            if allowed {
                Section("Calendars in the schedule") {
                    Text("Tick the calendars to show. Untick one to hide it.")
                        .foregroundStyle(.secondary)
                }
                ForEach(CalendarChoice.grouped(calendars), id: \.account) { group in
                    Section(group.account) {
                        ForEach(group.calendars) { calendar in
                            row(calendar)
                        }
                    }
                }
            } else {
                Section("Calendars in the schedule") {
                    Text("FocusBoard can't see your calendars yet.")
                    Button("Allow Calendar Access", action: allow)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 520)
    }

    private func row(_ calendar: CalendarChoice) -> some View {
        Toggle(isOn: Binding(get: { calendar.isShown }, set: { set(calendar.id, $0) })) {
            HStack(spacing: 8) {
                Circle().fill(Palette.staticColor(hex: calendar.colorHex, dark: scheme == .dark))
                    .frame(width: 10, height: 10)
                Text(calendar.title).lineLimit(1)
            }
        }
        .toggleStyle(.checkbox)
    }
}
