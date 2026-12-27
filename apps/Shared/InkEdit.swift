import DoodleKit
import PencilKit
import Foundation

/// An undo targets the strokes from one local action. Never replace a peer's
/// newly arrived ink with an old snapshot of the page.
struct InkEdit {
    let before: PKDrawing
    let after: PKDrawing

    func applied(to current: PKDrawing, undo: Bool) -> PKDrawing? {
        let source = (undo ? after : before).strokes
        let target = (undo ? before : after).strokes
        let from = Dictionary(uniqueKeysWithValues: source.map { ($0.id, $0) })
        let to = Dictionary(uniqueKeysWithValues: target.map { ($0.id, $0) })
        let present = Dictionary(uniqueKeysWithValues: current.strokes.map { ($0.id, $0) })
        var affected = Set(from.keys).symmetricDifference(to.keys)
        for (id, old) in from {
            if let new = to[id], !old.matches(new) { affected.insert(id) }
        }
        for id in affected {
            if let old = from[id] {
                guard let now = present[id], old.matches(now) else { return nil }
            } else if present[id] != nil { return nil }
        }
        var result = current.strokes.compactMap { affected.contains($0.id) ? to[$0.id] : $0 }
        for (index, stroke) in target.enumerated() where affected.contains(stroke.id) && from[stroke.id] == nil {
            let previous = index > 0 ? target[index - 1].id : nil
            let position = result.firstIndex { $0.id == previous }.map { $0 + 1 } ?? 0
            result.insert(stroke, at: position)
        }
        return PKDrawing(strokes: result)
    }
}
