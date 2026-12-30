import Automerge
import Foundation
import PencilKit

/// The index belongs to the last durable page. Only publish a change after SQLite commits.
struct InkIndex {
    enum Change {
        case unchanged
        case update(append: [PKStroke], replace: [PKStroke])
        case rebuild
    }

    // Keep just the latest stroke references to avoid materializing the old
    // PKDrawing on every callback. Never retain historical drawings here.
    private var before = [PKStroke]()
    private(set) var positions: [UUID: Int] = [:]

    init(_ drawing: PKDrawing) {
        apply(.rebuild, to: drawing)
    }

    mutating func apply(_ change: Change, to drawing: PKDrawing) {
        switch change {
        case .unchanged: break
        case let .update(append, replace):
            for stroke in replace {
                guard let offset = positions[stroke.id] else {
                    apply(.rebuild, to: drawing)
                    return
                }
                before[offset] = stroke
            }
            for stroke in append {
                positions[stroke.id] = before.count
                before.append(stroke)
            }
        case .rebuild:
            before = drawing.strokes
            positions = Dictionary(uniqueKeysWithValues: before.enumerated().map { ($1.id, $0) })
        }
    }

    /// A PencilKit callback supplies a snapshot. Verify unchanged strokes by identity,
    /// then attributes, including late pressure and same-ID transform changes. No
    /// sampling the ends of a drawing to guess that a change was append-only.
    func delta(to new: PKDrawing) -> InkDelta? {
        let after = new.strokes
        var result = InkDelta()
        var cursor = 0
        for stroke in after {
            if result.appended.isEmpty, cursor < before.count,
               (before[cursor] as PKStrokeReference) === (stroke as PKStrokeReference) {
                cursor += 1
                continue
            }
            if let offset = positions[stroke.id] {
                // Inserts in the middle, reorder and undo of an erasure use the
                // general order diff. Never change the order of overlapping ink.
                guard offset >= cursor, result.appended.isEmpty else { return nil }
                for i in cursor..<offset { result.removed.append((i, before[i].id)) }
                if !before[offset].matches(stroke) { result.changed.append(stroke) }
                cursor = offset + 1
            } else {
                result.appended.append(stroke)
            }
        }
        for i in cursor..<before.count { result.removed.append((i, before[i].id)) }
        return result
    }
}

struct InkDelta {
    var appended = [PKStroke]()
    var removed = [(Int, UUID)]()
    var changed = [PKStroke]()

    func write(to doc: Document, order: ObjId, ink: ObjId, count: Int) throws -> InkIndex.Change {
        for (offset, id) in removed.reversed() {
            try doc.delete(obj: order, index: UInt64(offset))
            try doc.delete(obj: ink, key: id.uuidString)
        }
        for (i, stroke) in appended.enumerated() {
            try doc.insert(obj: order, index: UInt64(count - removed.count + i), value: .String(stroke.id.uuidString))
        }
        for stroke in changed + appended {
            let bytes = PKDrawing(strokes: [stroke]).dataRepresentation()
            try doc.put(obj: ink, key: stroke.id.uuidString, value: .Bytes(bytes))
        }
        if !removed.isEmpty { return .rebuild }
        return .update(append: appended, replace: changed)
    }
}

/// Classify Automerge's resolved patches, never a hint supplied by a peer.
/// Return nil for shapes that need the authoritative order/conflict decoder.
struct ResolvedInk {
    var textChanged = false
    var puts = Set<UUID>()
    var deletes = Set<UUID>()
    var tail = [UUID]()
    var removed = [Range<Int>]()
    var notes = Set<String>()
    var boxes = Set<String>()

    init?(_ patches: [Patch], text: ObjId, order: ObjId, ink: ObjId, count: Int) {
        var length = count
        for patch in patches {
            if let first = patch.path.first, first.obj == .ROOT,
               case let .Key(key) = first.prop, key.hasPrefix(TextBlock.prefix) {
                boxes.insert(key)
                continue
            }
            switch patch.action {
            case let .Put(obj, .Key(key), _) where obj == .ROOT && key.hasPrefix(TextBlock.prefix):
                boxes.insert(key)
            case let .SpliceText(obj, _, _, _) where obj == text:
                textChanged = true
            case let .DeleteSeq(seq) where seq.obj == text:
                textChanged = true
            case let .Put(obj, .Key(key), _) where obj == ink:
                guard let id = UUID(uuidString: key), key == id.uuidString else { return nil }
                puts.insert(id)
            case let .DeleteMap(obj, key) where obj == ink:
                guard let id = UUID(uuidString: key), key == id.uuidString else { return nil }
                deletes.insert(id)
            case let .Insert(obj, offset, values) where obj == order && offset == UInt64(length):
                for value in values {
                    guard case let .Scalar(.String(key)) = value,
                          let id = UUID(uuidString: key), key == id.uuidString else { return nil }
                    tail.append(id)
                    length += 1
                }
            case let .DeleteSeq(seq) where seq.obj == order:
                guard tail.isEmpty, seq.index <= length, seq.length <= length - Int(seq.index) else { return nil }
                removed.append(Int(seq.index)..<Int(seq.index + seq.length))
                length -= Int(seq.length)
            case let .Put(obj, .Key(key), _) where obj == .ROOT && Annotation.isNoteKey(key):
                notes.insert(key)
            case let .DeleteMap(obj, key) where obj == .ROOT && Annotation.isNoteKey(key):
                notes.insert(key)
            default: return nil
            }
        }
    }

    /// Decode only changed payloads. In particular text-only deliveries never
    /// bridge PKDrawing.strokes. Deletion and move conflicts use full recovery.
    func apply(to page: inout Page, index: InkIndex, doc: Document, ink: ObjId, order: ObjId) throws -> InkIndex.Change? {
        let tailIDs = Set(tail)
        guard tailIDs.count == tail.count, tailIDs.isSubset(of: puts),
              tail.allSatisfy({ index.positions[$0] == nil && !page.hiddenConflicts.contains($0) }),
              puts.isDisjoint(with: deletes),
              doc.length(obj: order) == index.positions.count + tail.count - deletes.count else { return nil }
        let moves = puts.subtracting(tailIDs)
        var replacements = [PKStroke]()
        if !moves.isEmpty || !removed.isEmpty || !deletes.isEmpty {
            var strokes = page.drawing.strokes
            for id in moves {
                guard let i = index.positions[id] else { return nil }
                strokes[i] = try PageStore.stroke(id, in: doc, ink: ink)
                replacements.append(strokes[i])
            }
            var erased = Set<UUID>()
            for range in removed {
                erased.formUnion(strokes[range].map(\.id))
                strokes.removeSubrange(range)
            }
            guard erased == deletes else { return nil }
            page.drawing = PKDrawing(strokes: strokes)
        }
        let additions = try tail.map { try PageStore.stroke($0, in: doc, ink: ink) }
        if !additions.isEmpty {
            page.drawing.append(PKDrawing(strokes: additions))
        }
        if !removed.isEmpty { return .rebuild }
        return .update(append: additions, replace: replacements)
    }
}
