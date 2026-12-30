import Automerge
import CryptoKit
import Foundation
import GRDB
import ImageIO
import PencilKit
import UniformTypeIdentifiers

/// A disposable fast path. The durable journal (including packed blocks)
/// remains independently replayable even when this row cannot be read.
struct Recovery {
    static let byteLimit = 24 * 1024 * 1024
    let revision: Int
    let document: Document
    let drawing: PKDrawing

    static func prepare(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS recovery (
                slot INTEGER PRIMARY KEY CHECK(slot = 1),
                revision INTEGER NOT NULL, operation TEXT NOT NULL,
                pageID TEXT NOT NULL, heads BLOB NOT NULL,
                document BLOB NOT NULL, ink BLOB NOT NULL, checksum BLOB NOT NULL,
                preview BLOB, previewHash BLOB
            );
            CREATE TABLE IF NOT EXISTS history_blocks (
                first INTEGER PRIMARY KEY, last INTEGER NOT NULL, packed BLOB NOT NULL
            );
            """)
    }

    static func checksum(_ fields: Data...) -> Data {
        var hash = SHA256()
        for field in fields {
            withUnsafeBytes(of: UInt64(field.count).bigEndian) { hash.update(bufferPointer: $0) }
            hash.update(data: field)
        }
        return Data(hash.finalize())
    }

    static func read(_ db: Database) throws -> Recovery? {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT r.* FROM recovery r JOIN commits c USING (revision, operation)
            WHERE slot = 1 AND r.revision >= coalesce((SELECT max(last) FROM history_blocks), 0)
            AND length(document) + length(ink) + coalesce(length(preview), 0) <= ?
            """, arguments: [byteLimit]) else { return nil }
        let revision: Int = row["revision"], operation: String = row["operation"]
        let document: Data = row["document"], ink: Data = row["ink"], heads: Data = row["heads"]
        let pageID: String = row["pageID"]
        guard checksum(Data("\(revision)/\(operation)/\(pageID)".utf8), heads, document, ink) == row["checksum"] as Data
        else { return nil }
        let doc = try Document(document)
        guard doc.heads().raw() == heads,
              try doc.get(obj: .ROOT, key: "page") == .Scalar(.String(pageID)) else { return nil }
        let drawing = try PKDrawing(data: (ink as NSData).decompressed(using: .lzfse) as Data)
        return Recovery(revision: revision, document: doc, drawing: drawing)
    }

    static func preview(_ drawing: PKDrawing) -> Data? {
        guard !drawing.strokes.isEmpty else { return nil }
        let area = CGRect(x: 0, y: 0, width: Page.size.width, height: Page.size.height - Page.textHeight)
        let image = drawing.paperImage(from: area, scale: 1)
        #if os(macOS)
        let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        let pixels = image.cgImage
        #endif
        let data = NSMutableData()
        guard let pixels, let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(dest, pixels, nil)
        guard CGImageDestinationFinalize(dest), data.length <= 3 * 1024 * 1024 else { return nil }
        return data as Data
    }
}

/// Compress consecutive settled operations losslessly. A digest at the original
/// revision keeps duplicate delivery checks cheap. Never pack a pending send.
enum History {
    static func pack(_ db: Database, shared: Bool) throws {
        var start = try Int.fetchOne(db, sql: "SELECT max(last) FROM history_blocks") ?? 0
        let stop = try Int.fetchOne(db, sql: """
            SELECT min(revision) FROM commits c WHERE revision > 0 AND (? OR EXISTS(SELECT 1 FROM receipts))
            AND NOT EXISTS (SELECT 1 FROM receipts r WHERE r.operation = c.operation)
            """, arguments: [shared]) ?? Int.max
        while start < stop - 1 {
            try Task.checkCancellation()
            let cursor = try Row.fetchCursor(db, sql: """
                SELECT revision, payload FROM commits WHERE revision > ? AND revision < ?
                ORDER BY revision LIMIT 256
                """, arguments: [start, stop])
            var group = [Data]()
            var bytes = 0
            while bytes < 4 * 1024 * 1024, let row = try cursor.next() {
                guard row["revision"] as Int == start + group.count + 1 else { throw PageError.invalidDocument }
                let data: Data = row["payload"]
                group.append(data)
                bytes += data.count
            }
            guard !group.isEmpty else { return }
            let encoded = try PropertyListEncoder().encode(group)
            let packed = try (encoded as NSData).compressed(using: .lzfse) as Data
            guard packed.count + 32 * group.count < bytes else { return }
            guard try unpack(packed) == group else { throw PageError.invalidDocument }
            try db.execute(sql: "INSERT INTO history_blocks VALUES (?, ?, ?)",
                           arguments: [start + 1, start + group.count, packed])
            for data in group {
                start += 1
                try db.execute(sql: "UPDATE commits SET payload = ? WHERE revision = ?",
                               arguments: [Data(SHA256.hash(data: data)), start])
            }
        }
    }

    static func unpack(_ packed: Data) throws -> [Data] {
        let data = try (packed as NSData).decompressed(using: .lzfse) as Data
        return try PropertyListDecoder().decode([Data].self, from: data)
    }

    static func replay(_ db: Database, into doc: Document) throws -> Int {
        var revision = 0
        let blocks = try Row.fetchCursor(db, sql: "SELECT * FROM history_blocks ORDER BY first")
        while let row = try blocks.next() {
            let group = try unpack(row["packed"])
            guard !group.isEmpty, revision + 1 == row["first"] as Int,
                  revision + group.count == row["last"] as Int else { throw PageError.invalidDocument }
            let hashes = try Data.fetchAll(db, sql: """
                SELECT payload FROM commits WHERE revision BETWEEN ? AND ? ORDER BY revision
                """, arguments: [revision + 1, revision + group.count])
            guard hashes.count == group.count else { throw PageError.invalidDocument }
            for (payload, hash) in zip(group, hashes) {
                guard Data(SHA256.hash(data: payload)) == hash else { throw PageError.invalidDocument }
                try doc.applyEncodedChanges(encoded: payload)
                revision += 1
            }
        }
        let tail = try Row.fetchCursor(db, sql: "SELECT revision, payload FROM commits WHERE revision > ? ORDER BY revision",
                                       arguments: [revision])
        while let row = try tail.next() {
            revision += 1
            guard row["revision"] as Int == revision else { throw PageError.invalidDocument }
            try doc.applyEncodedChanges(encoded: row["payload"])
        }
        return revision
    }
}

extension PageStore {
    /// Read the small preview separately, before materializing the editable page.
    /// Any edit after the checkpoint invalidates it, even while offline.
    public static func preview(at url: URL, room: UUID?) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var config = Configuration()
        config.readonly = true
        return try DatabaseQueue(path: url.path, configuration: config).read { db in
            guard try db.tableExists("recovery"),
                  let row = try Row.fetchOne(db, sql: """
                    SELECT r.pageID, r.revision, r.operation, preview, previewHash
                    FROM recovery r JOIN commits c USING (revision, operation)
                    WHERE slot = 1 AND length(preview) <= 3145728 AND r.revision = (SELECT max(revision) FROM commits)
                    """), let data: Data = row["preview"], let hash: Data = row["previewHash"]
            else { return nil }
            let id: String = row["pageID"], revision: Int = row["revision"], op: String = row["operation"]
            guard room == nil || id == room?.uuidString,
                  Recovery.checksum(Data("\(revision)/\(op)/\(id)".utf8), data) == hash else { return nil }
            return data
        }
    }
}
