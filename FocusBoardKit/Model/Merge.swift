//
//  Merge.swift
//  FocusBoardKit
//
//  Google Tasks plus the plan file, as one board.
//
//  The rule is not "newest wins". Google Tasks decides whether a task exists and
//  what it says; the plan decides structure. Getting this backwards is how a task
//  ticked off on a phone comes back from the dead.
//

import Foundation

public enum Merge {

    public enum SourceID {
        public static let googleTasks = "google-tasks"
        public static let planFile = "plan"
    }

    /// Fields each source is allowed to win on:
    ///
    /// | field                                              | authority         |
    /// |----------------------------------------------------|-------------------|
    /// | item existence, `title`, `due`, `status`            | google-tasks      |
    /// | `spans`, `kind`, `spanId`, `blackouts`, ws colour/order | plan         |
    /// | `note`                                             | google-tasks → plan |
    public static func board(googleTasks: Board?,
                             planFile: Board?,
                             now: Date = Date()) -> Board {

        guard googleTasks != nil || planFile != nil else { return .empty }

        let gt = googleTasks ?? .empty
        let plan = planFile ?? .empty

        let planItems = Dictionary(plan.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let gtItemIds = Set(gt.items.map(\.id))

        // MARK: Items

        var merged: [Item] = []
        merged.reserveCapacity(gt.items.count + plan.items.count)

        // Everything Google Tasks knows about, decorated by the plan file.
        for item in gt.items {
            let planned = planItems[item.id]
            merged.append(Item(
                id: item.id,
                title: item.title,                                      // google-tasks
                workstreamId: item.workstreamId.isEmpty
                    ? (planned?.workstreamId ?? "") : item.workstreamId,
                due: item.due,                                          // google-tasks
                kind: planned?.kind ?? item.kind,                       // plan
                status: item.status,                                    // google-tasks
                note: item.note ?? planned?.note,                       // google-tasks → plan
                source: SourceID.googleTasks,
                url: item.url ?? planned?.url,
                spanId: planned?.spanId ?? item.spanId                  // plan
            ))
        }

        // Planned work that has not made it into the real list yet. Kept,
        // and flagged by source.
        for item in plan.items where !gtItemIds.contains(item.id) {
            merged.append(Item(
                id: item.id,
                title: item.title,
                workstreamId: item.workstreamId,
                due: item.due,
                kind: item.kind,
                status: item.status,
                note: item.note,
                source: SourceID.planFile,
                url: item.url,
                spanId: item.spanId
            ))
        }

        // MARK: Workstreams
        //
        // Existence and naming follow the Google Tasks parent tasks;
        // colour and order come from the plan file.

        let planWorkstreams = Dictionary(plan.workstreams.map { ($0.id, $0) },
                                         uniquingKeysWith: { first, _ in first })
        var workstreams: [Workstream] = gt.workstreams.map { ws in
            let planned = planWorkstreams[ws.id]
            return Workstream(
                id: ws.id,
                label: ws.label,
                glyph: ws.glyph.isEmpty ? (planned?.glyph ?? "") : ws.glyph,
                color: planned?.color ?? ws.color,                      // plan
                sourceParentId: ws.sourceParentId ?? planned?.sourceParentId,
                order: planned?.order ?? ws.order                       // plan
            )
        }
        // A workstream the plan file invented but Google Tasks has no parent for
        // is kept too, otherwise its items would have nowhere to hang.
        let gtWorkstreamIds = Set(gt.workstreams.map(\.id))
        workstreams.append(contentsOf: plan.workstreams.filter { !gtWorkstreamIds.contains($0.id) })
        workstreams.sort { ($0.order, $0.label) < ($1.order, $1.label) }

        // MARK: Structure
        //
        // Spans and blackouts are wholly the plan file's. Google Tasks cannot
        // express them, so there is nothing to reconcile — but a span may now
        // point at an item that was completed or deleted in Google Tasks, so
        // prune step ids that no longer resolve.

        let mergedItemIds = Set(merged.map(\.id))
        let spans: [Span] = plan.spans.map { span in
            Span(id: span.id,
                 label: span.label,
                 workstreamId: span.workstreamId,
                 start: span.start,
                 end: span.end,
                 milestoneItemId: span.milestoneItemId.flatMap { mergedItemIds.contains($0) ? $0 : nil },
                 stepItemIds: span.stepItemIds.filter { mergedItemIds.contains($0) },
                 confidence: span.confidence)
        }

        // MARK: Sources

        var sources: [Source] = []
        if let googleTasks {
            sources.append(contentsOf: googleTasks.sources.isEmpty
                ? [Source(id: SourceID.googleTasks, label: "Google Tasks",
                          fetchedAt: googleTasks.generatedAt, status: .ok,
                          itemCount: googleTasks.items.count)]
                : googleTasks.sources)
        }
        if let planFile {
            sources.append(contentsOf: planFile.sources.isEmpty
                ? [Source(id: SourceID.planFile, label: "Work plan",
                          fetchedAt: planFile.generatedAt, status: .ok,
                          itemCount: planFile.items.count)]
                : planFile.sources)
        }

        return Board(
            schemaVersion: Board.supportedSchemaVersion,
            generatedAt: now,
            timeZone: gt.timeZone ?? plan.timeZone ?? TimeZone.current.identifier,
            sources: sources,
            workstreams: workstreams,
            items: merged,
            spans: spans,
            blackouts: plan.blackouts                                   // plan
        )
    }
}
