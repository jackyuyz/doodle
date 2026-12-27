import AppKit
import DoodleKit
import PencilKit
import XCTest
import Testing
@testable import DoodleMac

// Run in the app host. PencilKit needs a bundle identifier when it imports
// strokes created by a different replica.
final class HostTests: XCTestCase {
    @MainActor func testSimulatorPageRendersAndRemainsEditable() async throws {
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "SimulatorPage", withExtension: "sqlite"))
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).sqlite")
        try FileManager.default.copyItem(at: source, to: url)
        let store = try PageStore(url: url)
        var page = await store.load()
        let ids = page.drawing.strokes.map(\.id)
        XCTAssertEqual(ids.count, 13)
        XCTAssertEqual(Set(ids).count, 13)
        let rect = CGRect(x: 0, y: 0, width: Page.size.width, height: Page.size.height - Page.textHeight)
        let image = page.drawing.image(from: rect, scale: 1)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        XCTAssertEqual(bitmap.pixelsWide, 768)
        let hit = (0..<bitmap.pixelsHigh).contains { y in
            (bitmap.colorAt(x: 384, y: y)?.alphaComponent ?? 0) > 0.5
        }
        XCTAssertTrue(hit)
        let screenshot = XCTAttachment(image: image)
        screenshot.lifetime = .keepAlways
        add(screenshot)
        page.text = "抛物线 y = x²"
        try await store.commit(page)
        let reopened = try await PageStore(url: url).load()
        XCTAssertEqual(reopened.text, page.text)
        XCTAssertEqual(reopened.drawing.strokes.map(\.id), ids)
    }
}

private func database() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "doodle-\(UUID()).sqlite")
}

@Test func selectionMoveEraseUndoAndRecover() async throws {
    let url = database()
    let store = try PageStore(url: url)
    var p = await store.load()
    p.drawing = SampleInk.parabola()
    let ids = p.drawing.strokes.map(\.id)
    let selected = Set(ids.prefix(3))
    let original = try #require(p.drawing.strokes.first)
    p.revision = try await store.commit(p)
    p.drawing.strokes = p.drawing.strokes.map { stroke in
        var moved = stroke
        if selected.contains(stroke.id) { moved.transform = .init(translationX: 42, y: 19) }
        return moved
    }
    p.revision = try await store.commit(p)
    let moved = p.drawing
    p.drawing.strokes.remove(at: 1)
    p.revision = try await store.commit(p)
    let erased = try await PageStore(url: url).load()
    #expect(erased.selection(selected).strokes.map(\.id) == [ids[0], ids[2]])
    p.drawing = moved
    p.revision = try await store.commit(p)
    let restored = try await PageStore(url: url).load()
    #expect(restored.drawing.strokes.map(\.id) == ids)
    #expect(restored.selection(selected).strokes.map(\.id) == Array(ids.prefix(3)))
    let first = try #require(restored.drawing.strokes.first)
    #expect(first.transform == CGAffineTransform(translationX: 42, y: 19))
    #expect(first.randomSeed == original.randomSeed)
    #expect(first.ink.inkType == original.ink.inkType)
    #expect(first.path.count == original.path.count)
    for (a, b) in zip(first.path, original.path) {
        #expect(a.location == b.location)
        #expect(a.size == b.size)
        #expect(abs(a.force - b.force) < 0.01)
    }
}

@Test func noOpAndTextUpdatePreserveInk() async throws {
    let url = database()
    let store = try PageStore(url: url)
    var page = await store.load()
    page.drawing = SampleInk.parabola()
    let ids = page.drawing.strokes.map(\.id)
    page.revision = try await store.commit(page)
    let unchanged = try await store.commit(page)
    #expect(unchanged == page.revision)
    for text in ["A", "A中文", "🖋中文", ""] {
        page.text = text
        page.revision = try await store.commit(page)
    }
    let restored = try await PageStore(url: url).load()
    #expect(restored.text.isEmpty)
    #expect(restored.drawing.strokes.map(\.id) == ids)
}

@Test func lassoAndMoveUseInkCoordinates() {
    let page = Page(drawing: SampleInk.parabola())
    let formula = Set(page.drawing.strokes.prefix(6).map(\.id))
    let path = CGPath(rect: CGRect(x: 64, y: 16, width: 160, height: 90), transform: nil)
    #expect(page.enclosed(by: path) == formula)
    let next = Page(drawing: page.moving(formula, by: CGSize(width: 0, height: 130)))
    #expect(next.enclosed(by: path).isEmpty)
    #expect(next.drawing.strokes.map(\.id) == page.drawing.strokes.map(\.id))
    #expect(next.stroke(at: CGPoint(x: 134, y: 190), radius: 5) == page.drawing.strokes[1].id)
}

@Test func concurrentInkAndDeletion() async throws {
    let room = UUID()
    let url = database()
    let a = try PageStore(url: database(), room: room)
    let b = try PageStore(url: url, room: room)
    var seed = await a.load()
    seed.drawing = SampleInk.parabola()
    try await a.commit(seed)
    let first = try #require(try await a.pending().first)
    for store in [a, b] { try await store.receive(first, sequence: 1) }
    var left = await a.load()
    var right = await b.load()
    let id = try #require(left.drawing.strokes.first?.id)
    left.drawing = left.moving([id], by: CGSize(width: 14, height: 9))
    left.drawing.strokes.append(SampleInk.parabola().strokes[1])
    right.drawing.strokes.removeFirst()
    right.drawing.strokes.append(SampleInk.parabola().strokes[2])
    right.text = "Graph"
    try await a.commit(left)
    try await b.commit(right)
    let move = try #require(try await a.pending().first)
    let erase = try #require(try await b.pending().first)
    print("Ink payloads in bytes · seed \(first.payload.count), move + insert \(move.payload.count), delete + insert + text \(erase.payload.count)")
    #expect(move.payload.count < first.payload.count)
    #expect(erase.payload.count < first.payload.count)
    for store in [a, b] {
        try await store.receive(erase, sequence: 2)
        try await store.receive(erase, sequence: 2)
        try await store.receive(move, sequence: 3)
    }
    let final = await a.load()
    let restored = try await PageStore(url: url, room: room).load()
    let ids = final.drawing.strokes.map(\.id)
    #expect(ids == restored.drawing.strokes.map(\.id))
    #expect(Set(ids) == Set(left.drawing.strokes.map(\.id) + right.drawing.strokes.map(\.id)).subtracting([id]))
    #expect(ids.count == 12)
    #expect(final.hiddenConflicts == [id])
    #expect(restored.hiddenConflicts == [id])
    #expect(restored.text == "Graph" && final.text == "Graph")
}

@Test func undoRespectsPeerInk() throws {
    let page = Page(drawing: SampleInk.parabola())
    let id = try #require(page.drawing.strokes.first?.id)
    let moved = page.moving([id], by: CGSize(width: 80, height: 0))
    let edit = InkEdit(before: page.drawing, after: moved)
    var current = moved
    let remote = SampleInk.parabola().strokes[0]
    current.strokes.append(remote)
    let result = try #require(edit.applied(to: current, undo: true))
    #expect(result.strokes.first?.transform == page.drawing.strokes.first?.transform)
    #expect(result.strokes.last?.id == remote.id)
    current.strokes.removeFirst()
    #expect(edit.applied(to: current, undo: true) == nil)
}

@Test func smallChangesAndUndoAfterReplay() async throws {
    let room = UUID()
    let a = try PageStore(url: database(), room: room)
    let b = try PageStore(url: database(), room: room)
    var page = await a.load()
    page.drawing = SampleInk.parabola()
    try await a.commit(page)
    let seed = try #require(try await a.pending().first)
    for store in [a, b] { try await store.receive(seed, sequence: 1) }
    page = await a.load()
    let original = page.drawing
    page.drawing.strokes.append(SampleInk.parabola().strokes[1])
    let edit = InkEdit(before: original, after: page.drawing)
    try await a.commit(page)
    let stroke = try #require(try await a.pending().first)
    for store in [a, b] { try await store.receive(stroke, sequence: 2) }
    var peer = await b.load()
    peer.text = "x"
    try await b.commit(peer)
    let character = try #require(try await b.pending().first)
    for store in [a, b] { try await store.receive(character, sequence: 3) }
    print("Delta bytes · seed \(seed.payload.count), one stroke \(stroke.payload.count), one character \(character.payload.count)")
    #expect(stroke.payload.count < seed.payload.count / 2)
    #expect(character.payload.count < seed.payload.count / 2)
    page = await a.load()
    page.drawing = try #require(edit.applied(to: page.drawing, undo: true))
    try await a.commit(page)
    let undo = try #require(try await a.pending().first)
    try await b.receive(undo, sequence: 4)
    let final = await b.load()
    #expect(final.text == "x")
    #expect(final.drawing.strokes.map(\.id) == original.strokes.map(\.id))
}
