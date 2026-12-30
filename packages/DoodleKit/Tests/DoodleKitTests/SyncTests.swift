import Foundation
import Testing
import CryptoKit
@testable import DoodleKit

private func file() -> URL { FileManager.default.temporaryDirectory.appending(path: "sync-\(UUID()).sqlite") }

@Test func offlineMerge() async throws {
    let room = UUID()
    let url = file()
    let a = try PageStore(url: file(), room: room)
    let b = try PageStore(url: url, room: room)
    var initial = await a.load()
    #expect(initial.frontier == (await b.load()).frontier)
    initial.text = "notes"
    try await a.commit(initial)
    let seed = try #require(try await a.pending().first)
    try await a.receive(seed, sequence: 1)
    try await b.receive(seed, sequence: 1)
    var left = await a.load()
    var right = await b.load()
    left.text = "My notes"
    right.text = "notes today"
    try await a.commit(left)
    try await b.commit(right)
    let restarted = try PageStore(url: url, room: room)
    let first = try #require(try await a.pending().first)
    let second = try #require(try await restarted.pending().first)
    await #expect(throws: SyncError.missingSequence) { try await restarted.receive(second, sequence: 3) }
    for store in [a, restarted] {
        try await store.receive(first, sequence: 2)
        try await store.receive(first, sequence: 2)
        try await store.receive(second, sequence: 3)
        let state = await store.load()
        #expect(state.text == "My notes today")
        #expect(try await store.pending().isEmpty)
        #expect(try await store.cursor() == 3)
    }
    let restored = try await PageStore(url: url, room: room).load()
    #expect(restored.text == "My notes today")
}

@Test func localInputDuringRemoteDelivery() async throws {
    let room = UUID()
    let a = try PageStore(url: file(), room: room)
    let b = try PageStore(url: file(), room: room)
    let base = await a.load()
    var remote = await b.load()
    remote.text = "Mac"
    try await b.commit(remote)
    try await a.receive(try #require(try await b.pending().first), sequence: 1)
    var typing = base
    typing.text = "iPad"
    let result = try await a.commitDraft(typing, from: base)
    #expect(result.merged.text.contains("Mac"))
    #expect(result.merged.text.contains("iPad"))
}

@Test func attachmentFollowsReference() async throws {
    let room = UUID()
    let a = try PageStore(url: file(), room: room)
    let b = try PageStore(url: file(), room: room)
    let bytes = Data("test".utf8)
    let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    try await a.registerAsset(digest)
    try await b.receive(try #require(try await a.pending().first), sequence: 1)
    #expect(await b.load().pendingAssets == [digest])
    await #expect(throws: SyncError.invalidMessage) { try await a.registerAsset(digest, bytes: Data()) }
    try await a.registerAsset(digest, bytes: bytes)
    try await b.receive(try #require(try await a.pending().last), sequence: 2)
    #expect(await b.load().pendingAssets.isEmpty)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DOODLE_TEST_PAIR"] != nil))
func liveWebSocket() async throws {
    let fileName = try #require(ProcessInfo.processInfo.environment["DOODLE_TEST_PAIR"])
    let config = try Pairing(String(contentsOfFile: fileName, encoding: .utf8))
    let url = file()
    let left = try PageStore(url: file(), room: config.room)
    let right = try PageStore(url: url, room: config.room)
    func start(_ store: PageStore) -> Task<Void, Never> {
        Task { await SyncSession(store: store, pairing: config) { _ in }.run() }
    }
    func waitFor(_ store: PageStore, _ count: Int) async throws {
        for _ in 0..<400 {
            if try await store.cursor() == count { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw SyncError.missingSequence
    }
    try await config.verify(historyAt: url)
    let first = start(left)
    let second = start(right)
    defer { first.cancel(); second.cancel() }
    var p = await left.load()
    p.text = "notes"
    try await left.commit(p)
    try await waitFor(right, 1)
    #expect(await right.load().text == "notes")
    try await config.verify(historyAt: url)
    // A stale restore can have the same cursor with a different last operation.
    let forkURL = file()
    let fork = try PageStore(url: forkURL, room: config.room)
    var other = await fork.load()
    other.text = "different"
    try await fork.commit(other)
    try await fork.receive(try #require(try await fork.pending().first), sequence: 1)
    other = await fork.load()
    other.text += " pending"
    try await fork.commit(other)
    await #expect(throws: SyncError.historyMismatch) { try await config.verify(historyAt: forkURL) }
    await #expect(throws: SyncError.historyMismatch) {
        try await SyncSession(store: fork, pairing: config) { _ in }.catchUp()
    }
    #expect(try await fork.pending().count == 1)
    #expect(try await right.cursor() == 1)
    second.cancel()
    await second.value
    var q = await right.load()
    q.text = "notes offline"
    try await right.commit(q)
    p = await left.load()
    p.text = "My notes"
    try await left.commit(p)
    try await waitFor(left, 2)
    let reopened = try PageStore(url: url, room: config.room)
    let third = start(reopened)
    defer { third.cancel() }
    try await waitFor(left, 3)
    try await waitFor(reopened, 3)
    #expect(await left.load().text == "My notes offline")
    #expect(await reopened.load().text == "My notes offline")

    guard let directory = ProcessInfo.processInfo.environment["DOODLE_TEST_CONTROL"] else { return }
    let pdf = try await checkPDFTransfer(config)
    let control = URL(filePath: directory)
    try Data().write(to: control.appending(path: "interrupt"))
    let stopped = control.appending(path: "stopped")
    for _ in 0..<200 {
        if FileManager.default.fileExists(atPath: stopped.path) { break }
        try await Task.sleep(for: .milliseconds(25))
    }
    try #require(FileManager.default.fileExists(atPath: stopped.path))
    p = await left.load()
    p.text = "New " + p.text
    try await left.commit(p)
    q = await reopened.load()
    q.text += " today"
    try await reopened.commit(q)
    third.cancel()
    await third.value
    let offline = try PageStore(url: url, room: config.room)
    #expect(await offline.load().text == "My notes offline today")
    #expect(try await offline.pending().count == 1)
    #expect(try await left.pending().count == 1)
    let fourth = start(offline)
    defer { fourth.cancel() }
    try Data().write(to: control.appending(path: "resume"))
    for store in [left, offline] {
        try await waitFor(store, 5)
        #expect(await store.load().text == "New My notes offline today")
        #expect(try await store.pending().isEmpty)
    }
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    #expect(try await pdf.transfer(in: folder, pairing: config, upload: false))
    #expect(try PDFSource.hash(Data(contentsOf: pdf.url(in: folder))) == pdf.digest)
}

@Test func pairingAndIsolation() async throws {
    let pin = String(repeating: "a", count: 64)
    let token = String(repeating: "b", count: 64)
    let first = try Pairing("localhost|8787|"+pin+"|"+token)
    let next = try Pairing("127.0.0.1|8788|"+pin+"|"+token)
    #expect(first.room == next.room)
    let stable = try Pairing("My-Mac.local|443|"+pin+"|"+token)
    #expect(stable.room == first.room && stable.host == "my-mac.local" && stable.port == 443)
    for host in ["", "-host", "host.", "host..local", "bad@host", "foo|80", String(repeating: "x", count: 64)] {
        #expect(throws: SyncError.invalidPairing) { try Pairing(host + "|8787|" + pin + "|" + token) }
    }
    #expect(throws: SyncError.invalidPairing) { try Pairing("host/path|8787|"+pin+"|"+token) }
    let local = try PageStore(url: file())
    await #expect(throws: SyncError.notShared) { try await local.pending() }
    await #expect(throws: SyncError.notShared) { try await local.cursor() }
}
