import Automerge
import CryptoKit
import Foundation
import GRDB
import PencilKit

/// Back up an old journal before adding tables or replacing any payloads.
/// SQLite includes committed WAL frames. Pairing files and preferences stay out.
enum Upgrade {
    static func fingerprint(_ queue: DatabaseQueue) throws -> Data {
        try queue.read { db in
            guard try String.fetchOne(db, sql: "PRAGMA quick_check") == "ok" else {
                throw PageError.invalidDocument
            }
            var hash = SHA256()
            let rows = try Row.fetchCursor(db, sql: "SELECT * FROM commits ORDER BY revision")
            while let row = try rows.next() {
                let revision: Int = row["revision"], op: String = row["operation"]
                hash.update(data: Recovery.checksum(Data("\(revision)/\(op)".utf8), row["payload"]))
            }
            // The first local-only build predates the relay and receipts.
            if try db.tableExists("receipts") {
                let receipts = try Row.fetchCursor(db, sql: "SELECT * FROM receipts ORDER BY sequence")
                while let row = try receipts.next() {
                    let sequence: Int = row["sequence"], op: String = row["operation"]
                    hash.update(data: Recovery.checksum(Data("ack/\(sequence)/\(op)".utf8)))
                }
            }
            return Data(hash.finalize())
        }
    }

    @discardableResult
    static func backupIfNeeded(_ queue: DatabaseQueue, url: URL) throws -> URL? {
        let legacy = try queue.read { db in
            try db.tableExists("commits") && !db.tableExists("history_blocks")
        }
        guard legacy else { return nil }
        let digest = try fingerprint(queue)
        let key = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        let folder = url.deletingLastPathComponent().appending(path: "Backups/Before-P1-5/\(key)")
        let file = folder.appending(path: url.lastPathComponent)
        let fm = FileManager.default
        if !fm.fileExists(atPath: file.path) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let stage = folder.appending(path: UUID().uuidString + ".partial")
            let copy = try DatabaseQueue(path: stage.path)
            try queue.backup(to: copy)
            guard try fingerprint(copy) == digest else { throw PageError.invalidDocument }
            try copy.close()
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stage.path)
            try fm.moveItem(at: stage, to: file)
        } else {
            var config = Configuration()
            config.readonly = true
            let existing = try DatabaseQueue(path: file.path, configuration: config)
            guard try fingerprint(existing) == digest else { throw PageError.invalidDocument }
        }
        return file
    }
}

#if DEBUG
extension PageStore {
    /// An explicit local rehearsal. Writes only the backup and memory databases.
    /// Return aggregate counts to the development runner, never note content.
    public static func rehearseUpgrade(at url: URL, room: UUID?) async throws -> String {
        var config = Configuration()
        config.readonly = true
        let source = try DatabaseQueue(path: url.path, configuration: config)
        let backup = try Upgrade.backupIfNeeded(source, url: url)
        let original = try DatabaseQueue(path: (backup ?? url).path, configuration: config)
        let stage = try DatabaseQueue()
        try original.backup(to: stage)
        let first = try PageStore(queue: stage, room: room)
        let page = await first.load()
        let pending = room == nil ? [] : try await first.pending(limit: -1)
        let cursor = room == nil ? 0 : try await first.cursor()
        if backup != nil { try await first.checkpoint(force: true) }
        let restored = try PageStore(queue: stage, room: room)
        let current = await restored.load()
        let rollback = try DatabaseQueue()
        try original.backup(to: rollback)
        let prior = try PageStore(queue: rollback, room: room)
        let baseline = await prior.load()
        for candidate in [current, baseline] {
            guard page.id == candidate.id, page.frontier == candidate.frontier,
                  page.revision == candidate.revision, page.text == candidate.text, page.textBlocks == candidate.textBlocks,
                  page.annotations == candidate.annotations, page.hiddenConflicts == candidate.hiddenConflicts,
                  page.pendingAssets == candidate.pendingAssets,
                  page.drawing.strokes.elementsEqual(candidate.drawing.strokes, by: {
                      $0.id == $1.id && $0.transform == $1.transform && $0.renderBounds == $1.renderBounds
                  }) else { throw PageError.invalidDocument }
        }
        if room != nil {
            for store in [prior, restored] {
                guard try await store.cursor() == cursor, try await store.pending(limit: -1) == pending else {
                    throw PageError.invalidDocument
                }
            }
        }
        let (blocks, preview) = try await stage.read { db in
            (try Int.fetchOne(db, sql: "SELECT count(*) FROM history_blocks") ?? 0,
             try Int.fetchOne(db, sql: "SELECT length(preview) FROM recovery") ?? 0)
        }
        let kind = room == nil ? "local" : "shared"
        let from = backup == nil ? "current" : "legacy"
        return "\(kind) \(from) revision=\(page.revision) strokes=\(page.drawing.strokes.count) notes=\(page.annotations.count) cursor=\(cursor) pending=\(pending.count) checkpoint=\(restored.recoveredRevision ?? -1) blocks=\(blocks) previewBytes=\(preview)"
    }
}
#endif
