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
