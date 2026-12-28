import DoodleKit
import PencilKit
import Foundation

/// Only the affected strokes survive in history. The two neighboring IDs let an
/// erasure be undone in paint order without reverting later edits by a peer.
struct InkEdit: Sendable {
    private struct Entry: Sendable {
        let stroke: PKStroke
        let left: UUID?
        let right: UUID?
    }

    private let removed: [Entry]
    private let added: [Entry]
    private let changed: [(old: PKStroke, new: PKStroke)]
    var retainedStrokeCount: Int { removed.count + added.count + changed.count * 2 }

    init(before: PKDrawing, after: PKDrawing) {
        let a = before.strokes, b = after.strokes
        var start = 0
        while start < min(a.count, b.count), a[start].matches(b[start]) { start += 1 }
        var endA = a.count, endB = b.count
        while endA > start, endB > start, a[endA - 1].matches(b[endB - 1]) {
            endA -= 1
            endB -= 1
        }
        let from = a[start..<endA], to = b[start..<endB]
        let old = Dictionary(uniqueKeysWithValues: from.map { ($0.id, $0) })
        // A change to the stacking order is a removal followed by insertion.
        let order = to.map(\.id).difference(from: from.map(\.id))
        var deleted = Set<UUID>(), inserted = Set<UUID>()
        for change in order {
            switch change {
            case .remove(_, let id, _): deleted.insert(id)
            case .insert(_, let id, _): inserted.insert(id)
            }
        }
        func entries(_ strokes: [PKStroke], _ range: Range<Int>, _ ids: Set<UUID>) -> [Entry] {
            range.compactMap { i in
                guard ids.contains(strokes[i].id) else { return nil }
                return Entry(stroke: strokes[i], left: i > 0 ? strokes[i - 1].id : nil,
                             right: i + 1 < strokes.count ? strokes[i + 1].id : nil)
            }
        }
        removed = entries(a, from.indices, deleted)
        added = entries(b, to.indices, inserted)
        changed = to.compactMap { stroke in
            guard !inserted.contains(stroke.id), let prior = old[stroke.id],
                  !prior.matches(stroke) else { return nil }
            return (prior, stroke)
        }
    }

    func applied(to current: PKDrawing, undo: Bool) -> PKDrawing? {
        let remove = undo ? added : removed
        let restore = undo ? removed : added
        var expected = Dictionary(uniqueKeysWithValues: remove.map { ($0.stroke.id, $0.stroke) })
        var replacements = [UUID: PKStroke]()
        for pair in changed {
            expected[pair.old.id] = undo ? pair.new : pair.old
            replacements[pair.old.id] = undo ? pair.old : pair.new
        }
        let restoring = Set(restore.map { $0.stroke.id })
        var result = [PKStroke]()
        for stroke in current.strokes {
            if let prior = expected.removeValue(forKey: stroke.id) {
                guard stroke.matches(prior) else { return nil }
                if let replacement = replacements[stroke.id] { result.append(replacement) }
            } else {
                guard !restoring.contains(stroke.id) else { return nil }
                result.append(stroke)
            }
        }
        guard expected.isEmpty else { return nil }
        for entry in restore {
            let offset: Int
            if let id = entry.left, let i = result.lastIndex(where: { $0.id == id }) {
                offset = i + 1
            } else if let id = entry.right, let i = result.firstIndex(where: { $0.id == id }) {
                offset = i
            } else {
                offset = entry.left == nil ? 0 : result.count
            }
            result.insert(entry.stroke, at: offset)
        }
        return PKDrawing(strokes: result)
    }
}

/// Reserve the undo slot immediately, even if the next action finishes first.
/// Snapshot comparison runs off the input thread and releases both drawings.
@MainActor @Observable final class InkHistoryEntry {
    private(set) var edit: InkEdit?

    init(before: PKDrawing, after: PKDrawing) {
        Task { [weak self] in
            let delta = await Task.detached(priority: .userInitiated) {
                InkEdit(before: before, after: after)
            }.value
            self?.edit = delta
        }
    }
}
