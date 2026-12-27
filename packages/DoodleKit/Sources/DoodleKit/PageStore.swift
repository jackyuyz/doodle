import Automerge
import Foundation
import GRDB
import PencilKit

public enum PageError: LocalizedError {
    case invalidDocument, staleEdit

    public var errorDescription: String? {
        switch self {
        case .invalidDocument: "This page is damaged or uses an unsupported version. Doodle kept the original file."
        case .staleEdit: "This page has changed. Reopen it before editing again."
        }
    }
}

/// SQLite is the durable journal of one Automerge document. Only a completed
/// database transaction advances the revision visible to the caller.
public actor PageStore {
    private let queue: DatabaseQueue
    private var document: Document
    private var page: Page

    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let queue = try DatabaseQueue(path: url.path)
        let (doc, page) = try queue.write { db -> (Document, Page) in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS commits (
                    revision INTEGER PRIMARY KEY,
                    operation TEXT UNIQUE NOT NULL,
                    payload BLOB NOT NULL
                )
                """)
            let rows = try Row.fetchCursor(db, sql: "SELECT revision, payload FROM commits ORDER BY revision")
            guard let first = try rows.next() else {
                let page = Page()
                let doc = Document()
                try doc.put(obj: .ROOT, key: "schema", value: .Uint(1))
                try doc.put(obj: .ROOT, key: "page", value: .String(page.id.uuidString))
                _ = try doc.putObject(obj: .ROOT, key: "text", ty: .Text)
                _ = try doc.putObject(obj: .ROOT, key: "order", ty: .List)
                _ = try doc.putObject(obj: .ROOT, key: "ink", ty: .Map)
                try db.execute(sql: "INSERT INTO commits VALUES (0, ?, ?)", arguments: [UUID().uuidString, doc.save()])
                return (doc, page)
            }
            guard first["revision"] as Int == 0 else { throw PageError.invalidDocument }
            let doc = try Document(first["payload"] as Data)
            var revision = 0
            while let row = try rows.next() {
                revision += 1
                guard row["revision"] as Int == revision else { throw PageError.invalidDocument }
                try doc.applyEncodedChanges(encoded: row["payload"])
            }
            return (doc, try Self.decode(doc, revision: revision))
        }
        self.queue = queue
        self.document = doc
        self.page = page
    }

    public func load() -> Page { page }

    private static func fields(_ doc: Document) throws -> (text: ObjId, order: ObjId, ink: ObjId) {
        guard case .Scalar(.Uint(1)) = try doc.get(obj: .ROOT, key: "schema"),
              case let .Object(text, .Text) = try doc.get(obj: .ROOT, key: "text"),
              case let .Object(order, .List) = try doc.get(obj: .ROOT, key: "order"),
              case let .Object(ink, .Map) = try doc.get(obj: .ROOT, key: "ink")
        else { throw PageError.invalidDocument }
        return (text, order, ink)
    }

    private static func decode(_ doc: Document, revision: Int) throws -> Page {
        let fields = try fields(doc)
        guard case let .Scalar(.String(rawID)) = try doc.get(obj: .ROOT, key: "page"),
              let id = UUID(uuidString: rawID) else { throw PageError.invalidDocument }
        var seen = Set<UUID>()
        let strokes = try doc.values(obj: fields.order).map { value -> PKStroke in
            guard case let .Scalar(.String(key)) = value,
                  let strokeID = UUID(uuidString: key), seen.insert(strokeID).inserted,
                  case let .Scalar(.Bytes(bytes)) = try doc.get(obj: fields.ink, key: key)
            else { throw PageError.invalidDocument }
            let drawing = try PKDrawing(data: bytes)
            guard drawing.strokes.count == 1, var stroke = drawing.strokes.first else {
                throw PageError.invalidDocument
            }
            stroke.id = strokeID
            return stroke
        }
        guard doc.length(obj: fields.ink) == UInt64(strokes.count) else { throw PageError.invalidDocument }
        return Page(id: id, drawing: PKDrawing(strokes: strokes), text: try doc.text(obj: fields.text), revision: revision)
    }

    @discardableResult
    public func commit(_ next: Page) throws -> Int {
        guard next.id == page.id, next.revision == page.revision else { throw PageError.staleEdit }
        let heads = document.heads()
        let op = UUID().uuidString
        do {
            let fields = try Self.fields(document)
            if next.text != page.text {
                try document.updateText(obj: fields.text, value: next.text)
            }
            if next.drawing != page.drawing || next.drawing.strokes.map(\.id) != page.drawing.strokes.map(\.id) {
                try updateInk(next.drawing, order: fields.order, ink: fields.ink)
            }
            document.commitWith(message: op)
            let changes = try document.encodeChangesSince(heads: heads)
            guard !changes.isEmpty else { return page.revision }
            let revision = page.revision + 1
            try queue.write { db in
                try db.execute(sql: "INSERT INTO commits VALUES (?, ?, ?)", arguments: [revision, op, changes])
            }
            page = next
            page.revision = revision
            return revision
        } catch {
            // Discard any speculative Automerge writes, including a failed SQLite commit.
            document = try document.forkAt(heads: heads)
            throw error
        }
    }

    private func updateInk(_ drawing: PKDrawing, order: ObjId, ink: ObjId) throws {
        let before = page.drawing.strokes
        let after = drawing.strokes
        let old = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
        let ids = after.map(\.id)
        let remaining = Set(ids)
        guard remaining.count == ids.count else { throw PageError.invalidDocument }
        for change in ids.difference(from: before.map(\.id)) {
            switch change {
            case let .remove(offset, id, _):
                try document.delete(obj: order, index: UInt64(offset))
                if !remaining.contains(id) { try document.delete(obj: ink, key: id.uuidString) }
            case let .insert(offset, id, _):
                try document.insert(obj: order, index: UInt64(offset), value: .String(id.uuidString))
            }
        }
        for stroke in after {
            // A PKDrawing has its own identity, so two new one-stroke drawings
            // compare unequal. Compare native stroke references before encoding.
            if let prior = old[stroke.id],
               (prior as PKStrokeReference) === (stroke as PKStrokeReference) { continue }
            let single = PKDrawing(strokes: [stroke])
            try document.put(obj: ink, key: stroke.id.uuidString, value: .Bytes(single.dataRepresentation()))
        }
    }
}
