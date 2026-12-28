import Foundation
import Testing
@testable import DoodleKit

private func path() -> URL { URL.temporaryDirectory.appending(path: "catalog-\(UUID()).sqlite") }

@Test func catalogOrderRecoveryAndIndependentPages() async throws {
    let url = path()
    let store = try PageStore(url: url)
    let book = UUID(), first = UUID(), second = UUID()
    _ = try await store.editLibrary(.newBook(id: book, firstPage: first, name: "  Analysis  "))
    _ = try await store.editLibrary(.newPage(id: second, book: book, name: "Exercises"))
    _ = try await store.editLibrary(.move(second, by: -1))
    _ = try await store.editLibrary(.rename(first, "Lecture"))
    try await store.checkpoint(force: true)
    _ = try await store.editLibrary(.trash(first, true))
    let trashed = try await store.editLibrary(.trash(book, true)).library
    #expect(trashed.trash.map(\.id) == [book])
    #expect(!trashed.visible(second))
    let restart = try PageStore(url: url)
    #expect(restart.recoveredRevision == 4)
    let partial = try await restart.editLibrary(.trash(book, false)).library
    #expect(partial.items[book]?.name == "Analysis")
    #expect(partial.pages(in: book).map(\.id) == [second])
    #expect(partial.trash.map(\.id) == [first])
    let restored = try await restart.editLibrary(.trash(first, false)).library
    #expect(restored.pages(in: book).map(\.name) == ["Exercises", "Lecture"])
    await #expect(throws: Library.Problem.self) { try await restart.editLibrary(.rename(book, "  ")) }
    #expect(try await PageStore(url: url).load().library == restored)
    let pageURL = path()
    let p = try PageStore(url: pageURL, localID: first)
    var draft = await p.load()
    draft.text = "First"
    try await p.commit(draft)
    #expect(try await PageStore(url: pageURL, localID: first).load().text == "First")
    #expect(throws: PageError.invalidDocument) { try PageStore(url: pageURL, localID: second) }
}

@Test func catalogMergesConcurrentRenameDeleteAndPageCreation() async throws {
    let room = Library.catalogID
    let a = try PageStore(url: path(), room: room), b = try PageStore(url: path(), room: room)
    let x = UUID(), y = UUID()
    _ = try await a.editLibrary(.newPage(id: x, book: Library.firstBook, name: "Left"))
    _ = try await b.editLibrary(.newPage(id: y, book: Library.firstBook, name: "Right"))
    _ = try await a.editLibrary(.rename(Library.firstPage, "Renamed"))
    _ = try await b.editLibrary(.trash(Library.firstPage, true))
    let packets = try await a.pending() + b.pending()
    for (index, packet) in packets.enumerated() {
        try await a.receive(packet, sequence: index + 1)
        try await b.receive(packet, sequence: index + 1)
    }
    let result = await a.load().library
    #expect(result == (await b.load()).library)
    #expect(result.trash.first?.name == "Renamed")
    #expect(Set(result.pages(in: Library.firstBook).map(\.id)) == [x, y])
    #expect(result.pages(in: Library.firstBook).map(\.id) == (await b.load()).library.pages(in: Library.firstBook).map(\.id))
}
