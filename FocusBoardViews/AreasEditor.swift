//
//  AreasEditor.swift
//  FocusBoardViews
//
//  The focus areas behind the legend: rename, recolour, add or remove one.
//  Kept in the "Focus days" list; the projects themselves stay as they are.
//

import SwiftUI
import FocusBoardKit

public struct AreasEditor: View {

    let presentation: FocusPresentation
    let dark: Bool

    @Environment(\.boardScale) private var s
    @Environment(\.focusEditing) private var editing
    @State private var names: [String: String] = [:]
    @State private var colouring: String?
    @FocusState private var typing: String?

    public init(presentation: FocusPresentation, dark: Bool) {
        self.presentation = presentation
        self.dark = dark
    }

    private var areas: [Workstream] { presentation.board.workstreams }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10 * s) {
            Text("Focus areas").font(.system(size: 15 * s, weight: .semibold))
            VStack(alignment: .leading, spacing: 6 * s) {
                ForEach(areas) { row($0) }
            }
            Button(action: add) {
                Label("Add focus area", systemImage: "plus").font(.system(size: 12.5 * s, weight: .medium))
                    .foregroundStyle(Color.accentColor).contentShape(Rectangle())
            }
            if !editing.days.removedAreas.isEmpty {
                Divider()
                ForEach(editing.days.removedAreas, id: \.self) { area in
                    Button("Put back \(area.label)") {
                        editing.change("Put back: \(area.label)") { $0.restore(area) }
                    }
                }
            }
            Text("Removing an area also removes its focus days. Its tasks stay in Google Tasks and turn grey here.")
                .font(.system(size: 11 * s)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain).font(.system(size: 12 * s))
        .padding(16 * s)
        .frame(width: 330 * s, alignment: .leading)
        .onChange(of: typing) { before, _ in before.map(rename) }
        .onDisappear { names.keys.forEach(rename) }
    }

    private func row(_ area: Workstream) -> some View {
        let color = Palette.staticColor(hex: Palette.hex(for: area), dark: dark)
        return VStack(alignment: .leading, spacing: 6 * s) {
            HStack(spacing: 8 * s) {
                Button { colouring = colouring == area.id ? nil : area.id } label: {
                    Circle().fill(color).frame(width: 15 * s, height: 15 * s)
                        .frame(width: 22 * s, height: 22 * s).contentShape(Rectangle())
                }
                .help("Change colour").accessibilityLabel("Colour of \(area.label)")
                TextField("Name", text: Binding(get: { names[area.id] ?? area.label }, set: { names[area.id] = $0 }))
                    .boardField(s)
                    .focused($typing, equals: area.id)
                    .onSubmit { rename(area.id) }
                Button {
                    names[area.id] = nil
                    editing.change("Removed: \(area.label)") { $0.remove(area, today: presentation.today) }
                } label: {
                    Image(systemName: "minus.circle").font(.system(size: 14 * s)).foregroundStyle(.secondary)
                        .frame(width: 22 * s, height: 22 * s).contentShape(Rectangle())
                }
                .help("Remove \(area.label)").accessibilityLabel("Remove \(area.label)")
            }
            if colouring == area.id {
                HStack(spacing: 7 * s) {
                    ForEach(Palette.choices, id: \.self) { hex in
                        Button {
                            editing.change("New colour: \(area.label)") { $0.change(area, color: hex) }
                            colouring = nil
                        } label: {
                            Circle().fill(Palette.staticColor(hex: hex, dark: dark)).frame(width: 18 * s, height: 18 * s)
                                .overlay(Circle().strokeBorder(.primary, lineWidth: area.color == hex ? 2 : 0))
                        }
                    }
                }
                .padding(.leading, 30 * s).padding(.bottom, 4 * s)
            }
        }
    }

    private func rename(_ id: String) {
        guard let name = names[id]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let area = areas.first(where: { $0.id == id }) else { return }
        names[id] = nil
        guard !name.isEmpty, name != area.label else { return }
        editing.change("Renamed: \(name)") { $0.change(area, label: name) }
    }

    private func add() {
        let used = Set(areas.map { $0.color.uppercased() })
        let color = Palette.choices.first { !used.contains($0) } ?? Palette.choices[areas.count % Palette.choices.count]
        var id = ""
        editing.change("Added a focus area") { id = $0.addArea("New focus area", color: color) }
        DispatchQueue.main.async { typing = id }
    }
}
