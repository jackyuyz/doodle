import Foundation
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
