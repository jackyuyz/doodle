import Automerge
import Foundation
import CryptoKit
import GRDB
import PencilKit

public enum PageError: LocalizedError, Equatable {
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
    private var index: InkIndex
    /// Checkpoint used at open, before replaying any subsequent edits.
    public nonisolated let recoveredRevision: Int?
    private var repairNeeded: Bool

    private let room: UUID?
    private var wake: AsyncStream<Void>.Continuation?

    func observeCommits(_ signal: AsyncStream<Void>.Continuation) {
        wake = signal
    }

    public init(url: URL, room: UUID? = nil, localID: UUID? = nil) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let queue = try DatabaseQueue(path: url.path)
        try Upgrade.backupIfNeeded(queue, url: url)
        try self.init(queue: queue, room: room, localID: localID)
    }

    init(queue: DatabaseQueue, room: UUID?, localID: UUID? = nil) throws {
        self.room = room
        let (doc, page, recovered, repair) = try queue.write { db -> (Document, Page, Int?, Bool) in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS commits (
                    revision INTEGER PRIMARY KEY,
                    operation TEXT UNIQUE NOT NULL,
                    payload BLOB NOT NULL
                )
                """)
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS receipts (
                    sequence INTEGER PRIMARY KEY, operation TEXT UNIQUE NOT NULL
                )
                """)
            try Recovery.prepare(db)
            guard let first = try Row.fetchOne(db, sql: "SELECT revision, payload FROM commits ORDER BY revision LIMIT 1") else {
                guard try Int.fetchOne(db, sql: "SELECT count(*) FROM history_blocks") == 0,
                      try Int.fetchOne(db, sql: "SELECT count(*) FROM recovery") == 0 else { throw PageError.invalidDocument }
                var page = Page(id: room ?? localID ?? UUID())
                let doc = Document()
                // Both clients must share the exact initial Automerge objects.
                // Never reuse the bootstrap actor for real edits.
                if let room { doc.actor = ActorId(uuid: room) }
                try doc.put(obj: .ROOT, key: "schema", value: .Uint(1))
                try doc.put(obj: .ROOT, key: "page", value: .String(page.id.uuidString))
                _ = try doc.putObject(obj: .ROOT, key: "text", ty: .Text)
                _ = try doc.putObject(obj: .ROOT, key: "order", ty: .List)
                _ = try doc.putObject(obj: .ROOT, key: "ink", ty: .Map)
                doc.commitWith(message: "Doodle v1", timestamp: Date(timeIntervalSince1970: 1))
                doc.actor = ActorId()
                page.frontier = doc.heads().raw()
                try db.execute(sql: "INSERT INTO commits VALUES (0, ?, ?)", arguments: [UUID().uuidString, doc.save()])
                return (doc, page, nil, false)
            }
            return try Self.readExisting(db, first: first)
        }
        if let room = room ?? localID, room != page.id { throw PageError.invalidDocument }
        self.recoveredRevision = recovered
        self.repairNeeded = repair
        self.queue = queue
        self.document = doc
        self.page = page
        self.index = InkIndex(page.drawing)
    }

    public func load() -> Page { page }

    /// Preview and export readers must never initialize blank journals or
    /// compete with the live sync writer for a write transaction.
    public static func snapshot(at url: URL, expected: UUID?) throws -> Page {
        var config = Configuration()
        config.readonly = true
        return try DatabaseQueue(path: url.path, configuration: config).read { db in
            guard let first = try Row.fetchOne(db, sql: "SELECT revision, payload FROM commits ORDER BY revision LIMIT 1")
            else { throw PageError.invalidDocument }
            let page = try readExisting(db, first: first).1
            if let expected, expected != page.id { throw PageError.invalidDocument }
            return page
        }
    }

    private static func readExisting(_ db: Database, first: Row) throws -> (Document, Page, Int?, Bool) {
        guard first["revision"] as Int == 0 else { throw PageError.invalidDocument }
        let last = try Int.fetchOne(db, sql: "SELECT max(revision) FROM commits") ?? 0
        guard last < Int.max, try Int.fetchOne(db, sql: "SELECT count(*) FROM commits") == last + 1 else {
            throw PageError.invalidDocument
        }
        if let checkpoint = try? Recovery.read(db),
           let restored = try? Self.restore(checkpoint, in: db) {
            return (checkpoint.document, restored, checkpoint.revision, false)
        }
        let doc = try Document(first["payload"] as Data)
        let revision = try History.replay(db, into: doc)
        let repair = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM recovery)") ?? false
        return (doc, try Self.decode(doc, revision: revision), nil, repair)
    }

    private static func restore(_ checkpoint: Recovery, in db: Database) throws -> Page {
        let doc = checkpoint.document
        var page = try decode(doc, revision: checkpoint.revision, cached: checkpoint.drawing)
        let tail = try Row.fetchCursor(db, sql: "SELECT payload FROM commits WHERE revision > ? ORDER BY revision",
                                       arguments: [page.revision])
        guard let first = try tail.next() else { return page }
        var index = InkIndex(page.drawing)
        var row: Row? = first
        while let current = row {
            let (updated, change) = try merge(current["payload"], into: doc, page: page, index: index)
            index.apply(change, to: updated.drawing)
            page = updated
            row = try tail.next()
        }
        return page
    }

    /// Run after an idle interval. Native encoding and preview rasterization do
    /// not hold the store actor. A newer revision always wins over this work.
    public func checkpoint(force: Bool = false) async throws {
        let source = page
        guard source.revision > 0 else { return }
        let previous = try await queue.read { db in
            try Int.fetchOne(db, sql: "SELECT revision FROM recovery WHERE slot = 1") ?? 0
        }
        guard force || repairNeeded || (previous != source.revision &&
            (source.revision - previous >= 32 || index.positions.count >= 2048)) else { return }
        try Task.checkCancellation()
        guard page.revision == source.revision else { return }
        let (ink, preview) = try await Task.detached(priority: .utility) {
            let ink = try (source.drawing.dataRepresentation() as NSData).compressed(using: .lzfse) as Data
            return (ink, Recovery.preview(source.drawing))
        }.value
        try Task.checkCancellation()
        guard page.revision == source.revision else { return }
        let saved = document.save()
        guard saved.count + ink.count + (preview?.count ?? 0) <= Recovery.byteLimit else { return }
        let id = source.id.uuidString
        let shared = room != nil
        try await queue.write { db in
            guard let op = try String.fetchOne(db, sql: """
                SELECT operation FROM commits WHERE revision = ? AND revision = (SELECT max(revision) FROM commits)
                """, arguments: [source.revision]) else { throw PageError.staleEdit }
            let key = Data("\(source.revision)/\(op)/\(id)".utf8)
            let hash = Recovery.checksum(key, source.frontier, saved, ink)
            let previewHash = preview.map { Recovery.checksum(key, $0) }
            try db.execute(sql: """
                INSERT OR REPLACE INTO recovery VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [source.revision, op, id, source.frontier, saved, ink, hash, preview, previewHash])
            try History.pack(db, shared: shared)
        }
        repairNeeded = false
    }

    private static func fields(_ doc: Document) throws -> (text: ObjId, order: ObjId, ink: ObjId) {
        guard case .Scalar(.Uint(1)) = try doc.get(obj: .ROOT, key: "schema"),
              case let .Object(text, .Text) = try doc.get(obj: .ROOT, key: "text"),
              case let .Object(order, .List) = try doc.get(obj: .ROOT, key: "order"),
              case let .Object(ink, .Map) = try doc.get(obj: .ROOT, key: "ink")
        else { throw PageError.invalidDocument }
        return (text, order, ink)
    }

    static func stroke(_ id: UUID, in doc: Document, ink: ObjId) throws -> PKStroke {
        guard case let .Scalar(.Bytes(bytes)) = try doc.get(obj: ink, key: id.uuidString) else {
            throw PageError.invalidDocument
        }
        let strokes = try PKDrawing(data: bytes).strokes
        guard strokes.count == 1, var stroke = strokes.first else { throw PageError.invalidDocument }
        stroke.id = id
        return stroke
    }

    private static func note(_ key: String, in doc: Document, pageID: UUID) throws -> Annotation? {
        guard let value = try doc.get(obj: .ROOT, key: key) else { return nil }
        guard case let .Scalar(.Bytes(data)) = value,
              let note = try? JSONDecoder().decode(Annotation.self, from: data),
              key == note.storageKey, note.pageID == pageID, note.isValid
        else { throw PageError.invalidDocument }
        return note
    }

    private static func merge(_ data: Data, into document: Document, page: Page, index: InkIndex) throws -> (Page, InkIndex.Change) {
        let patches = try document.applyEncodedChangesWithPatches(encoded: data)
        let fields = try Self.fields(document)
        var next = page
        next.revision += 1
        if let delta = ResolvedInk(patches, text: fields.text, order: fields.order,
                                   ink: fields.ink, count: index.positions.count),
           let change = try delta.apply(to: &next, index: index, doc: document, ink: fields.ink, order: fields.order) {
            if delta.textChanged { next.text = try document.text(obj: fields.text) }
            for key in delta.boxes {
                next.setBlock(try TextBlock.read(key, from: document))
            }
            for key in delta.notes {
                guard let id = UUID(uuidString: String(key.dropFirst(3))) else { throw PageError.invalidDocument }
                next.annotations[id] = try Self.note(key, in: document, pageID: page.id)
            }
            next.frontier = document.heads().raw()
            return (next, change)
        }
        return (try Self.decode(document, revision: next.revision), .rebuild)
    }

    private static func decode(_ doc: Document, revision: Int, cached: PKDrawing? = nil) throws -> Page {
        let fields = try fields(doc)
        guard case let .Scalar(.String(rawID)) = try doc.get(obj: .ROOT, key: "page"),
              let id = UUID(uuidString: rawID) else { throw PageError.invalidDocument }
        let native = cached?.strokes
        var seen = Set<UUID>()
        let strokes = try doc.values(obj: fields.order).compactMap { value -> PKStroke? in
            guard case let .Scalar(.String(key)) = value,
                  let strokeID = UUID(uuidString: key) else { throw PageError.invalidDocument }
            guard seen.insert(strokeID).inserted else { return nil }
            if let native {
                guard seen.count <= native.count else { throw PageError.invalidDocument }
                var item = native[seen.count - 1]
                if item.id != strokeID { item.id = strokeID }
                return item
            }
            return try stroke(strokeID, in: doc, ink: fields.ink)
        }
        if let native, seen.count != native.count { throw PageError.invalidDocument }
        var result = Page(id: id, drawing: PKDrawing(strokes: strokes), text: try doc.text(obj: fields.text), revision: revision)
        result.frontier = doc.heads().raw()
        var metadata = [String: String]()
        for key in doc.keys(obj: .ROOT) where key.hasPrefix("library:") {
            guard case let .Scalar(.String(value)) = try doc.get(obj: .ROOT, key: key) else {
                throw PageError.invalidDocument
            }
            metadata[String(key.dropFirst(8))] = value
        }
        if !metadata.isEmpty { result.library = try Library(fields: metadata) }
        for key in doc.keys(obj: .ROOT) where key.hasPrefix(TextBlock.prefix) {
            result.setBlock(try TextBlock.read(key, from: doc))
        }
        for key in doc.keys(obj: .ROOT) where Annotation.isNoteKey(key) {
            guard let note = try note(key, in: doc, pageID: id) else { throw PageError.invalidDocument }
            result.annotations[note.id] = note
        }
        // The order list controls visibility. A concurrent move can leave
        // bytes in the map after deletion. Retain them for recovery only.
        result.hiddenConflicts = Set(doc.keys(obj: fields.ink).compactMap(UUID.init(uuidString:))).subtracting(seen)
        for key in doc.keys(obj: .ROOT) where key.hasPrefix("ref:") {
            let hash = String(key.dropFirst(4))
            if let value = try doc.get(obj: .ROOT, key: "blob:" + hash) {
                guard case let .Scalar(.Bytes(data)) = value, digest(data) == hash else { throw SyncError.invalidMessage }
            } else { result.pendingAssets.insert(hash) }
        }
        return result
    }

    @discardableResult
    public func commit(_ next: Page) throws -> Int {
        guard next.revision == page.revision else { throw PageError.staleEdit }
        return try commitDraft(next, from: page).merged.revision
    }

    /// A frame may already be on screen when a remote commit lands. Author
    /// those keystrokes against their actual base, then merge into current heads.
    public func commitDraft(_ next: Page, from base: Page) throws -> (draft: Page, merged: Page) {
        guard next.id == page.id, base.id == page.id, let heads = base.frontier.heads(),
              !heads.isEmpty else { throw PageError.staleEdit }
        let current = document.heads()
        let concurrent = current != heads
        let branch = concurrent ? try document.forkAt(heads: heads) : document
        let op = UUID().uuidString
        do {
            let fields = try Self.fields(branch)
            if next.text != base.text { try branch.updateText(obj: fields.text, value: next.text) }
            if next.textBlocks != base.textBlocks {
                for (id, block) in next.textBlocks where block != base.textBlocks[id] {
                    try block.write(from: base.textBlocks[id], to: branch)
                }
            }
            var indexChange = InkIndex.Change.unchanged
            if next.inkVersion != base.inkVersion {
                if !concurrent, page.inkVersion == base.inkVersion,
                   branch.length(obj: fields.order) == UInt64(index.positions.count),
                   let delta = index.delta(to: next.drawing) {
                    indexChange = try delta.write(to: branch, order: fields.order, ink: fields.ink,
                                                  count: index.positions.count)
                } else {
                    try Self.updateInk(next.drawing, from: base, document: branch, order: fields.order, ink: fields.ink)
                    indexChange = .rebuild
                }
            }
            branch.commitWith(message: op)
            let changes = try branch.encodeChangesSince(heads: heads)
            guard !changes.isEmpty else { return (base, page) }
            var draft = next
            draft.frontier = branch.heads().raw()
            draft.revision = page.revision + 1
            let (merged, change) = concurrent ? try Self.merge(changes, into: document, page: page, index: index) : (draft, indexChange)
            try persist(operation: op, payload: changes, revision: merged.revision)
            index.apply(change, to: merged.drawing)
            page = merged
            return (draft, merged)
        } catch {
            document = try document.forkAt(heads: current)
            throw error
        }
    }

    /// Validate against the latest received ink and write one object in a single
    /// actor turn. Independent root keys preserve the shared v1 bootstrap heads.
    @discardableResult
    public func apply(_ edit: AnnotationEdit, undo: Bool = false) throws -> Page {
        let (id, value) = try edit.resolve(in: page, undo: undo)
        let heads = document.heads()
        let op = UUID().uuidString
        guard let key = (value ?? page.annotations[id])?.storageKey else { throw PageError.staleEdit }
        do {
            if let value {
                try document.put(obj: .ROOT, key: key, value: .Bytes(try JSONEncoder().encode(value)))
            } else {
                try document.delete(obj: .ROOT, key: key)
            }
            document.commitWith(message: op)
            let changes = try document.encodeChangesSince(heads: heads)
            let revision = page.revision + 1
            try persist(operation: op, payload: changes, revision: revision)
            page.annotations[id] = value
            page.revision = revision
            page.frontier = document.heads().raw()
            return page
        } catch {
            document = try document.forkAt(heads: heads)
            throw error
        }
    }

    /// Metadata commits have a separate store, journal and sync cursor.
    public func editLibrary(_ edit: Library.Edit) throws -> Page {
        var next = page
        let writes = try next.library.apply(edit)
        guard !writes.isEmpty else { return page }
        let heads = document.heads()
        let op = UUID().uuidString
        do {
            for (key, value) in writes {
                try document.put(obj: .ROOT, key: "library:" + key, value: .String(value))
            }
            document.commitWith(message: op)
            let changes = try document.encodeChangesSince(heads: heads)
            next.revision += 1
            next.frontier = document.heads().raw()
            try persist(operation: op, payload: changes, revision: next.revision)
            page = next
            return page
        } catch {
            document = try document.forkAt(heads: heads)
            throw error
        }
    }

    public static func hasPending(at url: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        var config = Configuration()
        config.readonly = true
        return try DatabaseQueue(path: url.path, configuration: config).read { db in
            try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM commits c WHERE revision > 0
                AND NOT EXISTS (SELECT 1 FROM receipts r WHERE r.operation = c.operation))
                """) ?? false
        }
    }

    private func persist(operation: String, payload: Data, revision: Int, sequence: Int? = nil) throws {
        try queue.write { db in
            try db.execute(sql: "INSERT INTO commits VALUES (?, ?, ?)", arguments: [revision, operation, payload])
            if let sequence {
                try db.execute(sql: "INSERT INTO receipts VALUES (?, ?)", arguments: [sequence, operation])
            }
        }
        if sequence == nil { wake?.yield() }
    }

    private static func updateInk(_ drawing: PKDrawing, from page: Page, document: Document, order: ObjId, ink: ObjId) throws {
        let before = page.drawing.strokes
        let after = drawing.strokes
        let old = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
        let ids = after.map(\.id)
        let remaining = Set(ids)
        guard remaining.count == ids.count else { throw PageError.invalidDocument }
        let original = try document.values(obj: order).map { value -> UUID in
            guard case let .Scalar(.String(raw)) = value, let id = UUID(uuidString: raw) else {
                throw PageError.invalidDocument
            }
            return id
        }
        for change in ids.difference(from: original) {
            switch change {
            case let .remove(offset, id, _):
                try document.delete(obj: order, index: UInt64(offset))
                if !remaining.contains(id) { try document.delete(obj: ink, key: id.uuidString) }
            case let .insert(offset, id, _):
                try document.insert(obj: order, index: UInt64(offset), value: .String(id.uuidString))
            }
        }
        for stroke in after {
            // Rebuilding a PKDrawing may replace wrappers even on unchanged strokes.
            if let prior = old[stroke.id], prior.matches(stroke) { continue }
            let single = PKDrawing(strokes: [stroke])
            try document.put(obj: ink, key: stroke.id.uuidString, value: .Bytes(single.dataRepresentation()))
        }
    }
}

extension PKStroke {
    public func matches(_ other: PKStroke) -> Bool {
        if (self as PKStrokeReference) === (other as PKStrokeReference) { return true }
        return id == other.id && transform == other.transform && path.id == other.path.id
            && randomSeed == other.randomSeed && ink.inkType == other.ink.inkType
            && ink.color == other.ink.color && mask == other.mask
            && renderGroupID == other.renderGroupID && renderState == other.renderState
    }
}

private func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

public struct ChangePacket: Codable, Sendable, Equatable {
    public let operation: String
    public let payload: Data
}

public enum SyncError: Error {
    case notShared, missingSequence, operationMismatch, invalidMessage, invalidPairing, historyMismatch
}

extension PageStore {
    // A sequence alone cannot distinguish two different histories of the same length.
    private static func handshake(_ db: Database, kind: String) throws -> RelayMessage {
        let row = try Row.fetchOne(db, sql: "SELECT sequence, operation FROM receipts ORDER BY sequence DESC LIMIT 1")
        return RelayMessage(kind: kind, seq: row?["sequence"] ?? 0, operation: row?["operation"])
    }

    func hello() throws -> RelayMessage {
        guard room != nil else { throw SyncError.notShared }
        return try queue.read { try Self.handshake($0, kind: "hello") }
    }

    static func check(at url: URL) throws -> RelayMessage {
        guard FileManager.default.fileExists(atPath: url.path) else { return RelayMessage(kind: "check", seq: 0) }
        var config = Configuration()
        config.readonly = true
        return try DatabaseQueue(path: url.path, configuration: config).read { try handshake($0, kind: "check") }
    }

    public func cursor() throws -> Int {
        guard room != nil else { throw SyncError.notShared }
        return try queue.read { db in
            try Int.fetchOne(db, sql: "SELECT max(sequence) FROM receipts") ?? 0
        }
    }

    public func pending(limit: Int = 32) throws -> [ChangePacket] {
        guard room != nil else { throw SyncError.notShared }
        return try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT operation, payload, revision <= coalesce((SELECT max(last) FROM history_blocks), 0) AS packed
                FROM commits WHERE revision > 0 AND NOT EXISTS (
                    SELECT 1 FROM receipts WHERE receipts.operation = commits.operation
                ) ORDER BY revision LIMIT ?
                """, arguments: [limit]).map { row in
                    guard !(row["packed"] as Bool) else { throw PageError.invalidDocument }
                    return ChangePacket(operation: row["operation"], payload: row["payload"])
                }
        }
    }

    // Echo of a local operation acknowledges durable relay storage. Remote
    // changes and their cursor commit together or neither advances.
    @discardableResult
    public func receive(_ packet: ChangePacket, sequence: Int) throws -> Page? {
        let previous = try cursor()
        guard sequence > 0, sequence <= previous + 1 else { throw SyncError.missingSequence }
        let known = try queue.write { db -> Bool in
            if let row = try Row.fetchOne(db, sql: """
                SELECT payload, revision <= coalesce((SELECT max(last) FROM history_blocks), 0) AS packed
                FROM commits WHERE operation = ?
                """, arguments: [packet.operation]) {
                let expected = row["packed"] as Bool ? Data(SHA256.hash(data: packet.payload)) : packet.payload
                guard row["payload"] as Data == expected else { throw SyncError.operationMismatch }
                if sequence <= previous {
                    let id = try String.fetchOne(db, sql: "SELECT operation FROM receipts WHERE sequence = ?", arguments: [sequence])
                    guard id == packet.operation else { throw SyncError.operationMismatch }
                } else {
                    try db.execute(sql: "INSERT INTO receipts VALUES (?, ?)", arguments: [sequence, packet.operation])
                }
                return true
            }
            guard sequence > previous else { throw SyncError.operationMismatch }
            return false
        }
        if known { return nil }
        let heads = document.heads()
        do {
            let (merged, change) = try Self.merge(packet.payload, into: document, page: page, index: index)
            guard document.heads() != heads else { throw SyncError.invalidMessage }
            guard merged.id == room else { throw SyncError.notShared }
            try persist(operation: packet.operation, payload: packet.payload, revision: merged.revision, sequence: sequence)
            index.apply(change, to: merged.drawing)
            page = merged
            return merged
        } catch {
            document = try document.forkAt(heads: heads)
            throw error
        }
    }

    /// One immutable asset can arrive later than its reference. Acknowledged
    /// bytes share the durable journal for the small M2 fixture.
    public func registerAsset(_ hash: String, bytes: Data? = nil) throws {
        guard room != nil, hash.count == 64, hash.allSatisfy(\.isHexDigit) else { throw SyncError.invalidMessage }
        let op = UUID().uuidString
        let heads = document.heads()
        do {
            if let bytes {
                guard digest(bytes) == hash else { throw SyncError.invalidMessage }
                try document.put(obj: .ROOT, key: "blob:" + hash, value: .Bytes(bytes))
            } else {
                try document.put(obj: .ROOT, key: "ref:" + hash, value: .Boolean(true))
            }
            document.commitWith(message: op)
            let updated = try Self.decode(document, revision: page.revision + 1)
            let data = try document.encodeChangesSince(heads: heads)
            if data.isEmpty { return }
            try persist(operation: op, payload: data, revision: updated.revision)
            index.apply(.rebuild, to: updated.drawing)
            page = updated
        } catch {
            document = try document.forkAt(heads: heads)
            throw error
        }
    }
}
