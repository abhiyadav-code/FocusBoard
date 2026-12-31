//
//  BoardControls.swift
//  FocusBoardViews
//
//  What every view in the window shares: the type scale, and changing tasks.
//

import SwiftUI
import FocusBoardKit

/// What can be done to a task, handed down so any row can do it.
struct TaskActions {
    /// Tasks just ticked off, still on screen for a moment.
    var done: Set<String> = []
    var change: (Item, TaskChange) -> Void = { _, _ in }
    var open: (URL) -> Void = { _ in }
}

/// Your changes to the focus days, and how a view saves more of them.
struct FocusEditing {
    var days = FocusDays()
    /// The message names the change next to its Undo button.
    var save: (_ days: FocusDays, _ message: String) -> Void = { _, _ in }

    func change(_ message: String, _ body: (inout FocusDays) -> Void) {
        var copy = days
        body(&copy)
        save(copy, message)
    }
}

private struct FocusEditingKey: EnvironmentKey { static let defaultValue = FocusEditing() }
private struct BoardScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
private struct TaskActionsKey: EnvironmentKey { static let defaultValue = TaskActions() }

extension EnvironmentValues {
    /// `WindowLayout.scale`. Multiply text sizes and spacing by it.
    var boardScale: CGFloat {
        get { self[BoardScaleKey.self] }
        set { self[BoardScaleKey.self] = newValue }
    }
    var focusEditing: FocusEditing {
        get { self[FocusEditingKey.self] }
        set { self[FocusEditingKey.self] = newValue }
    }
    var taskActions: TaskActions {
        get { self[TaskActionsKey.self] }
        set { self[TaskActionsKey.self] = newValue }
    }
}

/// A task's dot, which turns into a tick box under the pointer. The box is drawn
/// over the dot without taking more room, so nothing moves on hover.
struct TaskMark: View {
    let item: Item
    let color: Color
    let overdue: Bool
    let size: CGFloat
    let rowHovering: Bool

    @Environment(\.boardScale) private var s
    @Environment(\.taskActions) private var actions
    @State private var hovering = false

    var body: some View {
        let done = actions.done.contains(item.id)
        Button { if !done { actions.change(item, .completed(true)) } } label: {
            ZStack {
                if done {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 15 * s))
                        .foregroundStyle(.white, color)
                } else if item.googleTaskId != nil, rowHovering || hovering {
                    Image(systemName: hovering ? "checkmark.circle" : "circle")
                        .font(.system(size: 15 * s)).foregroundStyle(color)
                } else if overdue {
                    Circle().strokeBorder(color, lineWidth: 1.4 * s).frame(width: size, height: size)
                } else {
                    Circle().fill(color).frame(width: size, height: size)
                }
            }
            .frame(width: 18 * s, height: 18 * s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(item.googleTaskId == nil)
        .onHover { hovering = $0 }
        .help(item.googleTaskId == nil ? "" : "Mark as done")
        .accessibilityLabel("Mark \(item.title) as done")
        .frame(width: size, height: size)
    }
}

extension View {
    /// A text field that grows with the window's type. The system's own border
    /// keeps one height and cuts larger text off.
    func boardField(_ s: CGFloat) -> some View {
        textFieldStyle(.plain).font(.system(size: 13 * s))
            .padding(.horizontal, 8 * s).padding(.vertical, 5 * s)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
    }

    /// The grey rounded shape of a small choice.
    func boardChip(_ s: CGFloat, on: Bool = false) -> some View {
        font(.system(size: 12 * s, weight: .medium)).lineLimit(1).fixedSize()
            .padding(.horizontal, 10 * s).padding(.vertical, 5 * s)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(on ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.07)))
            .contentShape(Rectangle())
    }
}
