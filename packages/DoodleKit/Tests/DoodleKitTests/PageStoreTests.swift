import Foundation
import GRDB
import PencilKit
import Testing
@testable import DoodleKit

private func database() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "doodle-\(UUID()).sqlite")
}

@Test func roundTrip() async throws {
    let url = database()
    let store = try PageStore(url: url)
    var page = await store.load()
    page.text = "圆与坐标 🖋"
    page.revision = try await store.commit(page)
    let restored = try await PageStore(url: url).load()
    #expect(restored.id == page.id)
    #expect(restored.text == page.text)
    #expect(restored.revision == page.revision)
}

@Test func staleVersionCannotOverwriteSavedWork() async throws {
    let url = database()
    let store = try PageStore(url: url)
    var p = await store.load()
    p.text = "saved"
    try await store.commit(p)
    p.text = "stale"
    await #expect(throws: PageError.staleEdit) { try await store.commit(p) }
    let restored = try await PageStore(url: url).load()
    #expect(restored.text == "saved")
}

@Test func failedWriteDoesNotAdvanceLocalState() async throws {
    let url = database()
    let a = try PageStore(url: url)
    let b = try PageStore(url: url)
    var first = await a.load()
    var second = await b.load()
    first.text = "committed"
    second.text = "unacknowledged"
    try await a.commit(first)
    await #expect(throws: (any Error).self) { try await b.commit(second) }
    let previous = await b.load()
    #expect(previous.revision == 0)
    #expect(previous.text == "")
    let recovered = try await PageStore(url: url).load()
    #expect(recovered.text == "committed")
}

@Test func invalidOrUnboundInsertionIsAtomic() async throws {
    let url = database()
    let store = try PageStore(url: url, room: UUID())
    let base = await store.load()
    let note = Annotation(pageID: base.id, source: base.drawing, kind: .formula,
                          content: "x^2", model: "fixture")
    #expect(!note.isValid)
    await #expect(throws: PageError.staleEdit) {
        try await store.apply(.insert(note, reviewed: base.drawing))
    }
    #expect(try await store.pending().isEmpty)
    let restored = try await PageStore(url: url).load()
    #expect(restored.annotations.isEmpty && restored.revision == base.revision)
}

@Test func recoveryReplaysTailAndFallsBackToPackedHistory() async throws {
    let url = database()
    let store = try PageStore(url: url)
    var p = await store.load()
    for i in 1...40 {
        p.text += " \(i)"
        p.revision = try await store.commit(p)
    }
    try await store.checkpoint()
    let db = try DatabaseQueue(path: url.path)
    let packed = try await db.read { try Int.fetchOne($0, sql: "SELECT max(last) FROM history_blocks") }
    #expect(packed == 40)
    p.text += " tail"
    p.revision = try await store.commit(p)
    // Thumbnails and PDF export use the read-only path while the writer is live.
    #expect(try PageStore.snapshot(at: url, expected: p.id).text == p.text)
    #expect(throws: PageError.self) { try PageStore.snapshot(at: url, expected: UUID()) }
    let reopened = try PageStore(url: url)
    #expect(reopened.recoveredRevision == 40)
    #expect(await reopened.load().text == p.text)
    try await db.write { try $0.execute(sql: "UPDATE recovery SET document = x'00'") }
    #expect(try PageStore.snapshot(at: url, expected: p.id).text == p.text)
    let fallback = try PageStore(url: url)
    #expect(fallback.recoveredRevision == nil)
    #expect(await fallback.load().text == p.text)
    #expect(await fallback.load().frontier == (await store.load()).frontier)
    try await fallback.checkpoint()
    #expect(try PageStore(url: url).recoveredRevision == 41)
}

@Test func checkpointPreservesOfflineQueueAndDuplicateValidation() async throws {
    let room = UUID()
    let url = database()
    let a = try PageStore(url: url, room: room)
    let b = try PageStore(url: database(), room: room)
    var p = await a.load()
    for i in 1...35 {
        p.text += " \(i)"
        p.revision = try await a.commit(p)
        if i < 35 {
            let packet = try #require(try await a.pending().first)
            try await a.receive(packet, sequence: i)
            try await b.receive(packet, sequence: i)
        }
    }
    let queued = try #require(try await a.pending().first)
    try await a.checkpoint()
    let restored = try PageStore(url: url, room: room)
    #expect(try await restored.pending() == [queued])
    #expect(try await restored.cursor() == 34)
    var other = await b.load()
    other.text = "peer" + other.text
    try await b.commit(other)
    let peer = try #require(try await b.pending().first)
    for store in [restored, b] {
        try await store.receive(queued, sequence: 35)
        try await store.receive(peer, sequence: 36)
    }
    try await restored.checkpoint(force: true)
    let final = try PageStore(url: url, room: room)
    #expect(try await final.receive(queued, sequence: 35) == nil)
    let mismatch = ChangePacket(operation: queued.operation, payload: peer.payload)
    await #expect(throws: SyncError.operationMismatch) { try await final.receive(mismatch, sequence: 35) }
    #expect(try await final.cursor() == 36)
    #expect(try await final.pending().isEmpty)
    #expect(await final.load().text == "peer" + p.text)
    #expect(await final.load().frontier == (await b.load()).frontier)
}

@Test func interruptedCompactionRollsBackSnapshotAndPayloads() async throws {
    let url = database()
    let store = try PageStore(url: url)
    var p = await store.load()
    for i in 1...36 {
        p.text += " \(i)"
        p.revision = try await store.commit(p)
    }
    let db = try DatabaseQueue(path: url.path)
    try await db.write { db in
        try db.execute(sql: """
            CREATE TRIGGER fail_pack BEFORE UPDATE OF payload ON commits WHEN OLD.revision = 9
            BEGIN SELECT RAISE(ABORT, 'simulated interruption'); END
            """)
    }
    await #expect(throws: (any Error).self) { try await store.checkpoint() }
    let reopened = try PageStore(url: url)
    #expect(reopened.recoveredRevision == nil)
    #expect(await reopened.load().text == p.text)
    let count = try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM history_blocks") }
    #expect(count == 0)
    p.text += " saved after rollback"
    try await reopened.commit(p)
    #expect(try await PageStore(url: url).load().text == p.text)
}

@Test func legacyBackupRestoresPendingAndAcknowledgedOperations() async throws {
    let room = UUID()
    let seedURL = database()
    let seed = try PageStore(url: seedURL, room: room)
    var p = await seed.load()
    p.text = "first"
    p.revision = try await seed.commit(p)
    let first = try #require(try await seed.pending().first)
    try await seed.receive(first, sequence: 1)
    p.text += " offline"
    p.revision = try await seed.commit(p)
    let second = try #require(try await seed.pending().first)

    let url = database()
    let old = try DatabaseQueue(path: url.path)
    try await old.write { db in
        try db.execute(sql: """
            CREATE TABLE commits(revision INTEGER PRIMARY KEY, operation TEXT UNIQUE NOT NULL, payload BLOB NOT NULL);
            CREATE TABLE receipts(sequence INTEGER PRIMARY KEY, operation TEXT UNIQUE NOT NULL);
            """)
    }
    let seedReader = try DatabaseQueue(path: seedURL.path)
    let original = try #require(try await seedReader.read {
        try Data.fetchOne($0, sql: "SELECT payload FROM commits WHERE revision = 0")
    })
    try await old.write { db in
        try db.execute(sql: "INSERT INTO commits VALUES(0, ?, ?)", arguments: [UUID().uuidString, original])
        try db.execute(sql: "INSERT INTO commits VALUES(1, ?, ?)", arguments: [first.operation, first.payload])
        try db.execute(sql: "INSERT INTO commits VALUES(2, ?, ?)", arguments: [second.operation, second.payload])
        try db.execute(sql: "INSERT INTO receipts VALUES(1, ?)", arguments: [first.operation])
    }
    let backup = try #require(try Upgrade.backupIfNeeded(old, url: url))
    #expect(try Upgrade.backupIfNeeded(old, url: url) == backup)
    #if DEBUG
    let rehearsal = try await PageStore.rehearseUpgrade(at: url, room: room)
    #expect(rehearsal.contains("cursor=1 pending=1 checkpoint=2"))
    #endif
    #expect(try await old.read { try !$0.tableExists("history_blocks") })
    let upgraded = try PageStore(url: url, room: room)
    try await upgraded.checkpoint(force: true)
    #expect(try await upgraded.pending() == [second])
    let originalCopy = try DatabaseQueue(path: backup.path)
    #expect(try await originalCopy.read { try !$0.tableExists("recovery") })
    let restored = try DatabaseQueue()
    try originalCopy.backup(to: restored)
    let rollback = try PageStore(queue: restored, room: room)
    #expect(await rollback.load().text == p.text)
    #expect(try await rollback.pending() == [second])
    #expect(try await rollback.cursor() == 1)
}

@Test func textBlocksMergeAndRecoverWithoutMovingInk() async throws {
    let room = UUID(), file = database()
    let a = try PageStore(url: file, room: room)
    let b = try PageStore(url: database(), room: room)
    func deliver(_ source: PageStore, _ destination: PageStore, _ sequence: Int) async throws {
        let packet = try #require(try await source.pending().first)
        try await source.receive(packet, sequence: sequence)
        try await destination.receive(packet, sequence: sequence)
    }
    var left = await a.load()
    left.text = "Original heading"
    var block = TextBlock(placement: .init(x: 32, y: 45), text: "x = 2")
    left.setBlock(block)
    let other = TextBlock(placement: .init(x: 999, y: 999), text: "untouched")
    left.setBlock(other)
    #expect(other.placement.x == 528 && other.placement.y == 848)
    try await a.commit(left)
    try await deliver(a, b, 1)
    left = await a.load()
    var right = await b.load()
    let version = right.inkVersion
    var moved = block
    moved.placement = .init(x: 240, y: 330, width: 310)
    moved.text = "解 " + moved.text
    left.setBlock(moved)
    block.text += " cm"
    right.setBlock(block)
    try await a.commit(left)
    try await b.commit(right)
    try await deliver(a, b, 2)
    try await deliver(b, a, 3)
    left = await a.load()
    right = await b.load()
    #expect(left.textBlocks == right.textBlocks)
    #expect(right.inkVersion == version)
    var merged = try #require(left.textBlocks[block.id])
    #expect(merged.placement == moved.placement && merged.text == "解 x = 2 cm")
    merged.deleted = true
    left.setBlock(merged)
    var edit = try #require(right.textBlocks[block.id])
    edit.text += " ✅"
    right.setBlock(edit)
    try await a.commit(left)
    try await b.commit(right)
    try await deliver(a, b, 4)
    try await deliver(b, a, 5)
    try await a.checkpoint(force: true)
    let reopened = try PageStore(url: file, room: room)
    var copy = await reopened.load()
    #expect(copy.visibleBlocks == [other] && copy.text == "Original heading")
    var restored = try #require(copy.textBlocks[block.id])
    #expect(restored.text == edit.text && restored.deleted)
    restored.deleted = false
    copy.setBlock(restored)
    try await reopened.commit(copy)
    try await deliver(reopened, b, 6)
    let final = await b.load()
    #expect(final.visibleBlocks.count == 2 && final.textBlocks[block.id] == restored)
}

@Test func simultaneousBoxDragsKeepOneWholePlacement() async throws {
    let room = UUID(), leftURL = database(), rightURL = database()
    let left = try PageStore(url: leftURL, room: room)
    let right = try PageStore(url: rightURL, room: room)
    let box = TextBlock(placement: .init(x: 40, y: 50), text: "initial")
    var initial = await left.load()
    initial.setBlock(box)
    try await left.commit(initial)
    let seed = try #require(try await left.pending().first)
    try await left.receive(seed, sequence: 1)
    try await right.receive(seed, sequence: 1)
    var a = await left.load(), b = await right.load()
    var first = box, second = box
    first.placement = .init(x: 123.5, y: 340.25, width: 370)
    second.placement = .init(x: 50.25, y: 126, width: 148)
    a.setBlock(first)
    b.setBlock(second)
    try await left.commit(a)
    try await right.commit(b)
    let one = try #require(try await left.pending().first)
    let two = try #require(try await right.pending().first)
    for store in [left, right] {
        try await store.receive(one, sequence: 2)
        try await store.receive(two, sequence: 3)
        #expect(try await store.receive(two, sequence: 3) == nil)
    }
    let p = await left.load(), q = await right.load()
    #expect(p.textBlocks == q.textBlocks)
    #expect(p.visibleBlocks == [first] || p.visibleBlocks == [second])
    for url in [leftURL, rightURL] {
        let recovered = try await PageStore(url: url, room: room).load()
        #expect(recovered.textBlocks == p.textBlocks)
    }
}
