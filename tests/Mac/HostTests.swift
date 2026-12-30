import PDFKit
import AppKit
import Security
import WebKit
import DoodleKit
import PencilKit
import XCTest
import Testing
@testable import DoodleMac

// Run in the app host. PencilKit needs a bundle identifier when it imports
// strokes created by a different replica.
final class HostTests: XCTestCase {
    @MainActor func testOfflineAnswerLayout() async throws {
        let source = #"""
        ## Difference of squares
        Use **distribution** on \((x+y)(x-y)\).
        \[
        x(x-y)+y(x-y)=x^2-xy+xy-y^2
        \]
        1. Cancel like terms.
        2. The result is $x^2-y^2$.

        $$\frac{a}{\sqrt{b}}$$
        <script>window.injected = true</script>
        ![remote](https://example.invalid/image)
        """#
        var failed = false
        let view = AnswerBrowser(source: source, fontSize: 17) { failed = true }
        view.frame = NSRect(x: 0, y: 0, width: 370, height: 450)
        for _ in 0..<200 {
            if view.rendered || failed { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(failed)
        XCTAssertTrue(view.rendered)
        let valid = try await view.callAsyncJavaScript("""
            await document.fonts.ready
            const answer = document.querySelector('#answer')
            return !!answer && answer.querySelectorAll('h2, strong, li').length === 4
                && answer.querySelectorAll('.katex').length === 4
                && answer.querySelectorAll('.formula').length === 2
                && !!answer.querySelector('msup') && !!answer.querySelector('mfrac')
                && !!answer.querySelector('msqrt') && !answer.querySelector('script, img, a')
                && !window.injected && document.fonts.check('17px KaTeX_Main')
                && document.documentElement.scrollWidth <= window.innerWidth
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(valid as? Bool, true)
    }

    @MainActor func testEditableFormulaRendering() async throws {
        for source in [#"\frac{x^2}{2}"#, #"\frac{"#, #"\href{https://example.org}{x}"#] {
            var formulas: [String]?
            let view = AnswerBrowser(source: source, fontSize: 15, formula: true, compact: true,
                                     onRender: { formulas = $0 }) { XCTFail("Renderer failed") }
            view.frame = NSRect(x: 0, y: 0, width: 272, height: 78)
            for _ in 0..<120 {
                if view.rendered { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertTrue(view.rendered)
            XCTAssertEqual(formulas, source == #"\frac{x^2}{2}"# ? [source] : [])
        }
    }

    @MainActor func testSimulatorPageRendersAndRemainsEditable() async throws {
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "SimulatorPage", withExtension: "sqlite"))
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).sqlite")
        try FileManager.default.copyItem(at: source, to: url)
        #if DEBUG
        let rehearsal = try await PageStore.rehearseUpgrade(at: url, room: nil)
        XCTAssertTrue(rehearsal.contains("local legacy"))
        XCTAssertTrue(rehearsal.contains("strokes=13"))
        #endif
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

// Isolate every credential test from the real account and the network.
private func simulatedResponse(_ text: String) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "status": "completed", "output": [
            ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": text]]] as [String: Any]
        ]
    ] as [String: Any])
}

private actor Calls {
    var count = 0
    func record() { count += 1 }
}

@Test @MainActor func selectedInkOnly() throws {
    let ink = SampleInk.parabola()
    var page = Page(drawing: ink, text: "Private unselected note")
    // The x-axis and y-axis run inside the parabola's bounding box.
    let curve = try #require(ink.strokes.last)
    let snap = try InkSnapshot(page: page, selected: [curve.id])
    #expect(snap.drawing.strokes.map(\.id) == [curve.id])
    #expect(snap.preview.width > 300 && snap.preview.height > 200)
    #expect(snap.bounds.width < Page.size.width)
    var isolated = Page(drawing: PKDrawing(strokes: [curve]))
    let reference = try InkSnapshot(page: isolated, selected: [curve.id])
    #expect(snap.png == reference.png)
    let bitmap = NSBitmapImageRep(cgImage: snap.preview)
    let center = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2))
    #expect(center.redComponent > 0.95 && center.greenComponent > 0.95 && center.blueComponent > 0.95)
    let hasInk = (0..<bitmap.pixelsHigh).contains { y in
        (bitmap.colorAt(x: bitmap.pixelsWide / 2, y: y)?.redComponent ?? 1) < 0.8
    }
    #expect(hasInk)
    page.text += " updated"
    #expect(snap.matches(page))
    page.drawing = page.moving([curve.id], by: CGSize(width: 20, height: 10))
    #expect(!snap.matches(page))
    isolated.drawing = PKDrawing()
    #expect(throws: AIError.crop) { try InkSnapshot(page: isolated, selected: []) }
}

@Test @MainActor func privateKeyAndRequestBoundary() async throws {
    let vault = DeviceKey(account: UUID().uuidString)
    let first = UUID().uuidString
    let replacement = UUID().uuidString
    let localText = "Private " + UUID().uuidString
    let calls = Calls()
    let url = database()
    let store = try PageStore(url: url, room: UUID())
    var page = await store.load()
    page.drawing = SampleInk.parabola()
    page.text = localText
    page.revision = try await store.commit(page)
    let stroke = try #require(page.drawing.strokes.last)
    let snap = try InkSnapshot(page: page, selected: [stroke.id])
    let png = snap.png
    let question = "Why is this a parabola?"
    let client = OpenAI(vault: vault) { request in
        await calls.record()
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
        #expect(request.httpMethod == "POST")
        let data = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let input = try #require(body["input"] as? [[String: Any]])
        #expect(input.count == 1)
        let content = try #require(input.first?["content"] as? [[String: String]])
        #expect(body["store"] as? Bool == false)
        for secret in [first, replacement, localText, snap.pageID.uuidString, stroke.id.uuidString] {
            let leaked = data.range(of: Data(secret.utf8)) != nil
            #expect(!leaked)
        }
        let auth = request.value(forHTTPHeaderField: "Authorization")
        #expect(request.timeoutInterval == (content.count == 1 ? 45 : 90))
        if content.count == 1 {
            let valid = auth == "Bearer " + first
            #expect(valid)
            #expect(content[0]["text"] == OpenAI.testPrompt)
            #expect(body["instructions"] == nil)
            return (try simulatedResponse("OK"), 200)
        }
        let valid = auth == "Bearer " + replacement
        #expect(valid)
        try #require(content.count == 2)
        #expect(content[0]["text"] == question)
        let exact = content[1]["image_url"] == "data:image/png;base64," + png.base64EncodedString()
        #expect(exact)
        let text = body["text"] as? [String: Any]
        let format = text?["format"] as? [String: Any]
        #expect(format?["strict"] as? Bool == true)
        return (try simulatedResponse(#"{"explanation":"A quadratic graph."}"#), 200)
    }
    let empty = try await vault.list()
    #expect(empty.entries.isEmpty)
    await #expect(throws: AIError.missingKey) { try await client.testConnection(using: empty) }
    #expect(await calls.count == 0)
    let saved = try await vault.change(.add(name: "Personal", secret: first, remember: true), from: empty)
    try await client.testConnection(using: saved)
    let replaced = try await vault.change(.replace(replacement), from: saved)
    await #expect(throws: AIError.selectionChanged) { try await client.testConnection(using: saved) }
    await #expect(throws: AIError.invalidInput) { try await client.explain(png: png, question: replacement, using: replaced) }
    let answer = try await client.explain(png: png, question: question, using: replaced)
    #expect(answer == "A quadratic graph.")
    let bad = OpenAI(vault: vault) { _ in
        (Data("{\"error\":{\"message\":\"\(replacement)\"}}".utf8), 401)
    }
    do {
        try await bad.testConnection(using: replaced)
        Issue.record("Expected authentication failure")
    } catch {
        #expect(error as? AIError == .invalidKey)
        let disclosed = error.localizedDescription.contains(replacement)
        #expect(!disclosed)
    }
    for (code, expected) in [(URLError.Code.timedOut, AIError.timeout), (.notConnectedToInternet, .offline),
                             (.cannotFindHost, .dns), (.dnsLookupFailed, .dns)] {
        let offline = OpenAI(vault: vault) { _ in
            await calls.record()
            throw URLError(code)
        }
        await #expect(throws: expected) { try await offline.explain(png: png, question: question, using: replaced) }
    }
    let removed = try await vault.change(.remove, from: replaced)
    #expect(removed.entries.isEmpty)
    await #expect(throws: AIError.missingKey) { try await client.explain(png: png, question: question, using: removed) }
    // One connection check, one successful explanation and four transport failures.
    #expect(await calls.count == 6)
    let restored = await store.load()
    #expect(restored.text == localText && restored.revision == page.revision)
    let pending = try await store.pending()
    #expect(pending.count == 1)
    let files = try [Data(contentsOf: url), InkFile(restored.drawing).data] + pending.map(\.payload)
    for data in files {
        for secret in [first, replacement, question, answer] {
            let leaked = data.range(of: Data(secret.utf8)) != nil
            #expect(!leaked)
        }
    }
}

@Test func providerFailureRecovery() throws {
    for (status, expected) in [(401, AIError.invalidKey), (403, .access), (404, .access),
                               (429, .rateLimit), (503, .unavailable), (302, .unavailable), (200, .malformed)] {
        #expect(throws: expected) { try OpenAI.parse(Data(), status: status, structured: true) }
    }
    let quota = Data(#"{"error":{"code":"insufficient_quota"}}"#.utf8)
    #expect(throws: AIError.quota) { try OpenAI.parse(quota, status: 429, structured: true) }
    for text in ["plain", "{}", #"{"explanation":" "}"#, #"{"explanation":"ok","action":"erase"}"#] {
        let data = try simulatedResponse(text)
        #expect(throws: AIError.malformed) { try OpenAI.parse(data, status: 200, structured: true) }
    }
}

@Test func keychainRecoveryMessages() {
    let mismatch = AIError.keychain(errSecCSStaticCodeChanged).localizedDescription
    #expect(mismatch.contains("Quit Doodle"))
    #expect(mismatch.contains("-67034"))
    #expect(!mismatch.contains("Unlock"))
    #expect(AIError.keychain(errSecAuthFailed).localizedDescription.contains("permission"))
    #expect(AIError.keychain(errSecMissingEntitlement).localizedDescription.contains("signed"))
    #expect(AIError.keychain(errSecInteractionNotAllowed).localizedDescription.contains("Unlock"))
    #expect(AIError.keychain(errSecUserCanceled).localizedDescription.contains("cancelled"))
}

@Test func localKeySelectionAndLifetime() async throws {
    let account = UUID().uuidString
    let storage = OpenAIKeychain(service: "com.doodlenotes.openai.test." + account)
    let preference = storage.service + ".activeID"
    defer { UserDefaults.standard.removeObject(forKey: preference) }
    let original = UUID().uuidString
    let work = UUID().uuidString
    let temporary = UUID().uuidString
    let legacy = KeyList.Entry(id: "OpenAI", name: "Default", remembered: true)
    try storage.add(legacy, value: original)
    let vault = DeviceKey(account: account)
    let initial = try await vault.list()
    #expect(initial.active == legacy)
    let both = try await vault.change(.add(name: "Work", secret: work, remember: true), from: initial)
    let workEntry = try #require(both.active)
    #expect(workEntry.name == "Work")
    #expect(try await DeviceKey(account: account).list().active == workEntry)
    await #expect(throws: AIError.invalidLabel) {
        try await vault.change(.add(name: " work ", secret: temporary, remember: false), from: both)
    }
    let selected = try await vault.change(.activate(legacy.id), from: both)
    let client = OpenAI(vault: vault) { request in
        let correct = request.value(forHTTPHeaderField: "Authorization") == "Bearer " + original
        #expect(correct)
        return (try simulatedResponse("OK"), 200)
    }
    try await client.testConnection(using: selected)
    let session = try await vault.change(.add(name: "Travel", secret: temporary, remember: false), from: selected)
    #expect(session.active?.remembered == false)
    #expect(try await vault.read(for: session) == temporary)
    #expect(UserDefaults.standard.string(forKey: preference) == "")
    let restarted = try await DeviceKey(account: account).list()
    #expect(restarted.active == nil)
    #expect(restarted.entries == [legacy, workEntry])
    let again = try await vault.change(.activate(workEntry.id), from: session)
    let off = try await vault.change(.remember(false), from: again)
    #expect(try storage.entries() == [legacy])
    #expect(try await vault.read(for: off) == work)
    #expect(try await DeviceKey(account: account).list().active == nil)
    let on = try await vault.change(.remember(true), from: off)
    #expect(try await DeviceKey(account: account).list().active == workEntry)
    #expect(try storage.read(workEntry.id) == work)
    let removed = try await vault.change(.remove, from: on)
    #expect(removed.active == nil)
    #expect(try await DeviceKey(account: account).list().active == nil)
    let last = try await vault.change(.activate(legacy.id), from: removed)
    _ = try await vault.change(.remove, from: last)
    #expect(try storage.entries().isEmpty)
}

@Test func anchoredEditsAcrossDevices() async throws {
    let room = UUID()
    let url = database()
    let pad = try PageStore(url: database(), room: room)
    let mac = try PageStore(url: url, room: room)
    func deliver(_ sender: PageStore, _ sequence: Int) async throws {
        let packet = try #require(try await sender.pending().first)
        for store in [mac, pad] {
            try await store.receive(packet, sequence: sequence)
            try await store.receive(packet, sequence: sequence)
        }
    }
    var seed = await pad.load()
    seed.drawing = SampleInk.parabola()
    try await pad.commit(seed)
    try await deliver(pad, 1)
    let ids = Set(seed.drawing.strokes.prefix(3).map(\.id))
    let reviewed = seed.selection(ids)
    let comment = Annotation(pageID: room, source: reviewed, kind: .explanation, content: "**Distribute**", model: OpenAI.model)
    let math = Annotation(pageID: room, source: reviewed, kind: .formula, content: "y=x^2", model: OpenAI.model)
    let attach = AnnotationEdit.insert(comment, reviewed: reviewed)
    let insert = AnnotationEdit.insert(math, reviewed: reviewed)
    var peer = await mac.load()
    peer.drawing = peer.moving(ids, by: CGSize(width: 50, height: 30))
    try await mac.commit(peer)
    try await deliver(mac, 2)
    let shifted = await pad.load()
    #expect(shifted.accepts(reviewed))
    try await pad.apply(attach)
    await #expect(throws: PageError.staleEdit) { try await pad.apply(attach) }
    try await deliver(pad, 3)
    try await pad.apply(insert)
    try await deliver(pad, 4)
    peer = await mac.load()
    #expect(peer.annotations.count == 2)
    let placements = peer.placements()
    #expect(placements.count == 2)
    #expect(!placements[0].rect.intersects(placements[1].rect))
    let invalid = Annotation(pageID: room, source: reviewed, kind: .formula, content: " ", model: OpenAI.model)
    await #expect(throws: PageError.invalidDocument) { try await pad.apply(.insert(invalid, reviewed: reviewed)) }
    #expect(try await pad.pending().isEmpty)
    #expect(peer.annotations[math.id]?.model == OpenAI.model)
    let rect = try #require(comment.anchor(in: peer))
    #expect(abs(rect.midX - reviewed.bounds.midX - 50) < 1)
    try await mac.apply(.revise(math, latex: "y=x^3"))
    try await deliver(mac, 5)
    peer = await mac.load()
    peer.text = "Keep this"
    peer.drawing = peer.moving(ids, by: CGSize(width: 0, height: 65))
    try await mac.commit(peer)
    try await deliver(mac, 6)
    await #expect(throws: PageError.staleEdit) { try await pad.apply(insert, undo: true) }
    try await pad.apply(attach, undo: true)
    try await deliver(pad, 7)
    let restored = try await PageStore(url: url, room: room).load()
    #expect(restored.annotations == (await pad.load()).annotations)
    #expect(restored.annotations.count == 1)
    let formula = try #require(restored.annotations[math.id])
    #expect(formula.content == "y=x^3" && formula.edited)
    #expect(restored.drawing.strokes.count == seed.drawing.strokes.count && restored.text == "Keep this")
    let moved = try #require(formula.anchor(in: restored))
    #expect(abs(moved.midY - rect.midY - 65) < 1)
    peer = await mac.load()
    peer.drawing.strokes[0].ink = PKInk(.pen, color: .red)
    try await mac.commit(peer)
    try await deliver(mac, 8)
    await #expect(throws: PageError.staleEdit) { try await pad.apply(attach) }
    peer = await mac.load()
    peer.drawing.strokes.removeFirst()
    try await mac.commit(peer)
    try await deliver(mac, 9)
    await #expect(throws: PageError.staleEdit) { try await pad.apply(attach) }
    #expect(try await pad.pending().isEmpty)
    #expect(formula.anchor(in: await pad.load()) == nil)
}

@Test func reviewedSelectionRequiresRigidTranslation() throws {
    var page = Page(drawing: SampleInk.parabola())
    let ids = Set(page.drawing.strokes.prefix(3).map(\.id))
    let original = page.selection(ids)
    page.drawing = page.moving(ids, by: CGSize(width: 23, height: 42))
    #expect(page.accepts(original))
    let first = try #require(original.strokes.first)
    page.drawing = page.moving([first.id], by: CGSize(width: 10, height: 0))
    #expect(!page.accepts(original))
    let note = Annotation(pageID: page.id, source: original, kind: .formula, content: "y=x^2", model: "fixture")
    // The other strokes of the graph occupy both sides of the selection.
    let crowded = try #require(page.placements(including: note).first)
    #expect(crowded.collapsed)
    #expect(!crowded.rect.intersects(page.selection(ids).bounds))
    page.drawing = original
    let clear = try #require(page.placements(including: note).first)
    #expect(!clear.collapsed)
    #expect(!clear.rect.intersects(original.bounds))
}

/// Opt in with a fresh loopback relay. PencilKit needs the native app host.
@Test(.enabled(if: ProcessInfo.processInfo.environment["DOODLE_M4_TEST_PAIR"] != nil))
func liveAnnotationSync() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DOODLE_M4_TEST_PAIR"])
    let config = try Pairing(String(contentsOfFile: path, encoding: .utf8))
    try #require(config.host == "127.0.0.1")
    let a = try PageStore(url: database(), room: config.room)
    let b = try PageStore(url: database(), room: config.room)
    let first = Task { await SyncSession(store: a, pairing: config) { _ in }.run() }
    let second = Task { await SyncSession(store: b, pairing: config) { _ in }.run() }
    defer { first.cancel(); second.cancel() }
    func sync(_ sequence: Int) async throws {
        for store in [a, b] {
            for _ in 0..<240 {
                if try await store.cursor() == sequence { break }
                try await Task.sleep(for: .milliseconds(40))
            }
            try #require(try await store.cursor() == sequence)
        }
    }
    var seed = await a.load()
    seed.drawing = SampleInk.parabola()
    try await a.commit(seed)
    try await sync(1)
    let source = seed.selection(Set(seed.drawing.strokes.prefix(6).map(\.id)))
    let math = Annotation(pageID: config.room, source: source, kind: .formula, content: "y=x^2", model: "fixture")
    let note = Annotation(pageID: config.room, source: source, kind: .explanation, content: "Square x.", model: "fixture")
    try await a.apply(.insert(math, reviewed: source))
    try await sync(2)
    try await b.apply(.revise(math, latex: "y=x^2+1"))
    try await sync(3)
    let attach = AnnotationEdit.insert(note, reviewed: source)
    try await a.apply(attach)
    try await sync(4)
    var other = await b.load()
    #expect(other.annotations.count == 2)
    other.text = "Independent edit"
    try await b.commit(other)
    try await sync(5)
    try await a.apply(attach, undo: true)
    try await sync(6)
    for store in [a, b] {
        let final = await store.load()
        #expect(final.text == other.text && final.annotations.count == 1)
        #expect(final.annotations[math.id]?.content == "y=x^2+1")
        #expect(final.drawing.strokes.map(\.id) == seed.drawing.strokes.map(\.id))
        #expect(try await store.pending().isEmpty)
    }
}

#if PHASE0_BENCH
import Automerge
import CryptoKit

/// Compare identical samples in two disposable documents. Never opens a user page.
@Test func phaseZeroInkEncoding() throws {
    let inline = Document()
    let refs = Document()
    let maps = try [inline, refs].map { doc in
        let ink = try doc.putObject(obj: .ROOT, key: "ink", ty: .Map)
        let order = try doc.putObject(obj: .ROOT, key: "order", ty: .List)
        return (ink, order)
    }
    var assets = [Data:Data]()
    for i in 0..<50000 {
        try autoreleasepool {
            let x = CGFloat(i % 32) * 21 + 28
            let y = CGFloat((i / 32) % 32) * 18 + 26
            let points = (0..<12).map { n in
                PKStrokePoint(location: CGPoint(x: x + CGFloat(n), y: y + 5 * sin(CGFloat(n) / 3)),
                              timeOffset: Double(n) * 0.006, size: CGSize(width: 2, height: 2),
                              opacity: 1, force: 0.7, azimuth: 0, altitude: .pi / 2)
            }
            let pen = PKStroke(ink: PKInk(.pen, color: .black),
                               path: PKStrokePath(controlPoints: points, creationDate: Date()))
            let id = pen.id.uuidString
            let data = PKDrawing(strokes: [pen]).dataRepresentation()
            let hash = Data(SHA256.hash(data: data))
            assets[hash] = data
            for (j, doc) in [inline, refs].enumerated() {
                try doc.insert(obj: maps[j].1, index: UInt64(i), value: .String(id))
                try doc.put(obj: maps[j].0, key: id, value: .Bytes(j == 0 ? data : hash))
            }
        }
        if [1000, 10000, 50000].contains(i + 1) {
            let a = inline.save()
            let b = refs.save()
            let bytes = assets.values.reduce(0) { $0 + $1.count }
            print("P0 encoding count=\(i + 1) inline=\(a.count) references=\(b.count) rawAssets=\(bytes) unique=\(assets.count)")
            #expect(inline.keys(obj: maps[0].0).count == i + 1)
            #expect(refs.keys(obj: maps[1].0).count == i + 1)
        }
    }
}
#endif

/// Check every incremental result against the independent journal decoder.
/// Include a middle edit with an unchanged prefix and suffix before an append.
@Test func incrementalInkMatchesJournal() async throws {
    let room = UUID()
    let local = database(), remote = database()
    let a = try PageStore(url: local, room: room)
    let b = try PageStore(url: remote, room: room)
    var page = await a.load()
    let sample = SampleInk.parabola().strokes
    for step in 1...10 {
        switch step {
        case 1: page.drawing = PKDrawing(strokes: sample.prefix(6))
        case 2:
            page.drawing = page.moving([sample[2].id], by: CGSize(width: 23, height: 2))
            page.drawing.strokes.append(sample[6])
        case 3: page.text = "Text only 🖋"
        case 4: page.drawing.strokes.remove(at: 3)
        case 5: page.drawing.strokes.insert(sample[3], at: 3)
        case 6: page.drawing.strokes.swapAt(2, 4)
        case 7:
            page.drawing.strokes.remove(at: 4)
            page.drawing.strokes.removeFirst()
            page.drawing.strokes.append(contentsOf: sample.suffix(2))
            page.text = ""
        case 8: page.drawing = page.moving([sample[4].id], by: CGSize(width: 3, height: 17))
        case 9: page.drawing = PKDrawing()
        default: page.drawing = PKDrawing(strokes: sample)
        }
        page.revision = try await a.commit(page)
        #expect(page.revision == step)
        let packet = try #require(try await a.pending().first)
        let applied = try #require(try await b.receive(packet, sequence: step))
        try await a.receive(packet, sequence: step)
        #expect(try await b.receive(packet, sequence: step) == nil)
        for result in [applied, try await PageStore(url: remote, room: room).load(),
                       try await PageStore(url: local, room: room).load()] {
            #expect(result.text == page.text && result.revision == step)
            #expect(result.hiddenConflicts.isEmpty)
            #expect(result.drawing.strokes.map(\.id) == page.drawing.strokes.map(\.id))
            #expect(result.drawing.strokes.map(\.transform) == page.drawing.strokes.map(\.transform))
        }
    }
}

@Test func concurrentDraftAndFailedInkSaveKeepIndexConsistent() async throws {
    let room = UUID()
    let url = database()
    let a = try PageStore(url: url, room: room)
    let b = try PageStore(url: database(), room: room)
    let sample = SampleInk.parabola().strokes
    let base = await a.load()
    var left = base, right = await b.load()
    left.drawing = PKDrawing(strokes: sample.prefix(2))
    right.drawing = PKDrawing(strokes: sample.suffix(2))
    try await b.commit(right)
    try await a.receive(try #require(try await b.pending().first), sequence: 1)
    let result = try await a.commitDraft(left, from: base)
    #expect(result.draft.drawing.strokes.count == 2)
    #expect(result.merged.drawing.strokes.count == 4)
    var next = result.merged
    next.drawing.strokes.append(sample[4])
    next.revision = try await a.commit(next)
    let stale = try PageStore(url: url, room: room)
    var failed = await stale.load()
    failed.drawing.strokes.removeFirst()
    next.text = "saved"
    try await a.commit(next)
    await #expect(throws: (any Error).self) { try await stale.commit(failed) }
    let original = await stale.load()
    #expect(original.drawing.strokes.map(\.id) == next.drawing.strokes.map(\.id))
    let reopened = try await PageStore(url: url, room: room).load()
    #expect(reopened.drawing.strokes.map(\.id) == next.drawing.strokes.map(\.id))
    #expect(reopened.text == next.text)
}

@Test func gridPreservesHitOrderAndLassoGeometry() {
    var page = Page(drawing: SampleInk.parabola())
    var grid = InkGrid()
    grid.update(page.drawing)
    let ids = Set(page.drawing.strokes.suffix(3).map(\.id))
    for _ in 0..<2 {
        for x in stride(from: 0, through: 704, by: 64) {
            for y in [64, 128, 320, 384, 512, 640] {
                let point = CGPoint(x: x, y: y)
                #expect(grid.stroke(at: point, radius: 10) == page.stroke(at: point, radius: 10))
                let path = CGPath(ellipseIn: CGRect(x: x - 90, y: y - 100, width: 180, height: 200), transform: nil)
                #expect(grid.enclosed(by: path) == page.enclosed(by: path))
            }
        }
        #expect(grid.selection(ids).strokes.map(\.id) == page.selection(ids).strokes.map(\.id))
        page.drawing = page.moving(ids, by: CGSize(width: 32, height: 121))
        grid.update(page.drawing)
    }
    let overlap = SampleInk.parabola().strokes[6]
    page.drawing.strokes.append(overlap)
    grid.update(page.drawing)
    #expect(grid.stroke(at: CGPoint(x: 384, y: 392), radius: 10) == overlap.id)
}

@Test func tilesInvalidateBothSidesOfMovesAndClearErasedInk() async throws {
    let renderer = InkTileRenderer()
    let sample = SampleInk.parabola().strokes
    var page = Page(drawing: PKDrawing(strokes: [sample[6]]))
    let first = try await renderer.render(page)
    #expect(first.images.count >= 5) // horizontal axis crosses tile boundaries
    page.text = "No paint"
    let typed = try await renderer.render(page)
    #expect(typed.redrawn.isEmpty)
    page.drawing.strokes.append(sample[0])
    let append = try await renderer.render(page)
    #expect(append.redrawn == [0])
    for (cell, image) in first.images { #expect(append.images[cell] === image) }
    page.drawing = page.moving([sample[0].id], by: CGSize(width: 256, height: 512))
    let moved = try await renderer.render(page)
    #expect(moved.redrawn == [0, 26])
    #expect(moved.images[0] == nil && moved.images[26] != nil)
    page.drawing.strokes.removeLast()
    let erased = try await renderer.render(page)
    #expect(erased.redrawn == [26])
    #expect(Set(erased.images.keys) == Set(first.images.keys))
    page.drawing = PKDrawing()
    let empty = try await renderer.render(page)
    #expect(empty.images.isEmpty)
    let switched = try await renderer.render(Page(drawing: PKDrawing(strokes: [sample[1]])))
    // The short horizontal stroke spans x=120…148 across the 128-point seam.
    #expect(Set(switched.images.keys) == [0, 1])
}

@Test func compactUndoRetainsOnlyChangedInk() throws {
    let original = SampleInk.parabola()
    var appended = original
    let extra = SampleInk.parabola().strokes[0]
    appended.strokes.append(extra)
    let add = InkEdit(before: original, after: appended)
    #expect(add.retainedStrokeCount == 1)
    var erased = appended
    erased.strokes.removeSubrange(2...4)
    erased.strokes.removeFirst()
    let erase = InkEdit(before: appended, after: erased)
    #expect(erase.retainedStrokeCount == 4)
    let peer = SampleInk.parabola().strokes[1]
    erased.strokes.append(peer)
    let restored = try #require(erase.applied(to: erased, undo: true))
    #expect(restored.strokes.map(\.id) == appended.strokes.map(\.id) + [peer.id])
    #expect(erase.applied(to: restored, undo: false)?.strokes.map(\.id) == erased.strokes.map(\.id))
    let moved = Page(drawing: appended).moving([extra.id], by: CGSize(width: 10, height: 16))
    #expect(add.applied(to: moved, undo: true) == nil)
    #expect(InkEdit(before: appended, after: moved).retainedStrokeCount == 2)
    var reordered = original
    reordered.strokes.swapAt(1, 4)
    let swap = InkEdit(before: original, after: reordered)
    #expect(swap.applied(to: reordered, undo: true)?.strokes.map(\.id) == original.strokes.map(\.id))
    #expect(swap.applied(to: original, undo: false)?.strokes.map(\.id) == reordered.strokes.map(\.id))
}

@Test func checkpointRestoresNativeInkAndReplaysMovement() async throws {
    let url = database()
    let room = UUID()
    let store = try PageStore(url: url, room: room)
    var page = await store.load()
    page.drawing = SampleInk.parabola()
    page.revision = try await store.commit(page)
    let packet = try #require(try await store.pending().first)
    try await store.receive(packet, sequence: 1)
    try await store.checkpoint(force: true)
    #expect(try PageStore.preview(at: url, room: UUID()) == nil)
    let preview = try #require(try PageStore.preview(at: url, room: room))
    #expect(NSImage(data: preview) != nil)
    let cached = try PageStore(url: url, room: room)
    #expect(cached.recoveredRevision == 1)
    let initial = await cached.load()
    #expect(initial.drawing.strokes.map(\.id) == page.drawing.strokes.map(\.id))
    #expect(initial.drawing.bounds == page.drawing.bounds)
    let stroke = page.drawing.strokes[6]
    page.drawing = page.moving([stroke.id], by: CGSize(width: 10, height: 34))
    page.revision = try await store.commit(page)
    page.drawing.strokes.removeFirst()
    page.revision = try await store.commit(page)
    #expect(try PageStore.preview(at: url, room: room) == nil)
    let reopened = try PageStore(url: url, room: room)
    #expect(reopened.recoveredRevision == 1)
    let after = await reopened.load()
    #expect(after.drawing.strokes.map(\.id) == page.drawing.strokes.map(\.id))
    #expect(after.drawing.strokes[5].transform == page.drawing.strokes[5].transform)
    #expect(try await reopened.pending().count == 2)
    #expect(try await reopened.receive(packet, sequence: 1) == nil)
}

@Test func evictedTilesRebuildWithoutLosingVisibleInk() async throws {
    let renderer = InkTileRenderer(budget: 1)
    let page = Page(drawing: SampleInk.parabola())
    let first = try await renderer.render(page)
    #expect(!first.images.isEmpty)
    #expect(await renderer.retainedBytes == 0)
    let again = try await renderer.render(page)
    #expect(again.redrawn == Set(first.images.keys))
    #expect(Set(again.images.keys) == Set(first.images.keys))
    await renderer.discard()
    #expect(await renderer.selectionGrid(for: page.inkVersion) == nil)
    let fresh = try await renderer.render(page)
    #expect(Set(fresh.images.keys) == Set(first.images.keys))
}

@Test func recoveryKeepsFormulaAnchorsAndAnEditDuringCheckpoint() async throws {
    let url = database()
    let store = try PageStore(url: url)
    var page = await store.load()
    page.drawing = SampleInk.parabola()
    page.revision = try await store.commit(page)
    let source = PKDrawing(strokes: [page.drawing.strokes[6]])
    let note = Annotation(pageID: page.id, source: source, kind: .formula, content: "x^2", model: "fixture")
    page = try await store.apply(.insert(note, reviewed: source))
    try await store.checkpoint(force: true)
    let base = try PageStore(url: url)
    #expect(base.recoveredRevision == page.revision)
    let loaded = await base.load()
    #expect(loaded.annotations[note.id] == note)
    #expect(note.anchor(in: loaded) == note.originalBounds)
    let job = Task { try await store.checkpoint(force: true) }
    page.text = "Edit while checkpointing"
    page.revision = try await store.commit(page)
    try await job.value
    let reopened = try PageStore(url: url)
    let after = await reopened.load()
    #expect(after.text == page.text)
    #expect(after.annotations[note.id] == note)
    #expect(after.drawing.strokes.map(\.id) == page.drawing.strokes.map(\.id))
}

@Test @MainActor func librarySwitchProtectsUnsavedInkAndRestoresSelection() async throws {
    let route = LibraryLocation(root: URL.temporaryDirectory.appending(path: UUID().uuidString), pairing: nil)
    let app = Editor()
    await app.openLibrary(route)
    let legacyID = app.page.id
    app.changeInk(SampleInk.parabola())
    for _ in 0..<200 where app.saving { try await Task.sleep(for: .milliseconds(10)) }
    let original = app.page.drawing.strokes.map(\.id)
    let page = UUID()
    try await app.editLibrary(.newPage(id: page, book: Library.firstBook, name: "Next"))
    app.beginStroke()
    await app.navigate(to: page)
    #expect(app.page.id == legacyID)
    app.endStroke()
    try await Task.sleep(for: .milliseconds(160))
    app.selected = Set(original)
    await app.navigate(to: page)
    #expect(app.page.id == page && app.selected.isEmpty && app.page.drawing.strokes.isEmpty)
    #expect(!app.canUndo && !app.canRedo)
    app.setText("Second page")
    for _ in 0..<200 where app.saving { try await Task.sleep(for: .milliseconds(10)) }
    let reopened = Editor()
    await reopened.openLibrary(route)
    #expect(reopened.page.id == page && reopened.page.text == "Second page")
    await reopened.navigate(to: Library.firstPage)
    #expect(reopened.page.id == legacyID && reopened.page.text.isEmpty)
    #expect(reopened.page.drawing.strokes.map(\.id) == original)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DOODLE_M4_TEST_PAIR"] != nil))
@MainActor func rejectStaleRelayAndKeepLocalChanges() async throws {
    let file = try #require(ProcessInfo.processInfo.environment["DOODLE_M4_TEST_PAIR"])
    let code = try String(contentsOfFile: file, encoding: .utf8)
    let pair = try Pairing(code)
    try #require(pair.host == "127.0.0.1")
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let route = LibraryLocation(root: root, pairing: pair)
    let editor = Editor()
    defer { editor.stopSync() }
    await editor.openLibrary(LibraryLocation(root: root, pairing: nil))
    // Manufacture a previously acknowledged first change absent from the relay.
    let page = try route.open(Library.firstPage)
    var draft = await page.load()
    draft.text = "Previously acknowledged"
    try await page.commit(draft)
    try await page.receive(try #require(try await page.pending().first), sequence: 1)
    draft = await page.load()
    draft.text += " and an offline addition"
    try await page.commit(draft)
    await #expect(throws: SyncError.historyMismatch) { try await editor.connectRelay(code) }
    #expect(!editor.shared && editor.pairing == nil)
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Doodle.doodlepair").path))
    await editor.openLibrary(route)
    for _ in 0..<200 {
        if editor.syncStatus == "History mismatch" { break }
        try await Task.sleep(for: .milliseconds(25))
    }
    #expect(editor.syncStatus == "History mismatch")
    #expect(editor.page.text == draft.text)
    #expect(try await page.pending().count == 1)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DOODLE_M4_TEST_PAIR"] != nil))
@MainActor func liveLibraryAndInactivePageSync() async throws {
    let file = try #require(ProcessInfo.processInfo.environment["DOODLE_M4_TEST_PAIR"])
    let pair = try Pairing(String(contentsOfFile: file, encoding: .utf8))
    try #require(pair.host == "127.0.0.1")
    let left = LibraryLocation(root: URL.temporaryDirectory.appending(path: UUID().uuidString), pairing: pair)
    let right = LibraryLocation(root: URL.temporaryDirectory.appending(path: UUID().uuidString), pairing: pair)
    let a = Editor(), b = Editor()
    defer { a.stopSync(); b.stopSync() }
    func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw SyncError.missingSequence
    }
    await a.openLibrary(left)
    await b.openLibrary(right)
    try await waitFor { a.syncStatus == "Synced" && b.syncStatus == "Synced" }
    let book = UUID(), first = UUID(), second = UUID()
    try await a.editLibrary(.newBook(id: book, firstPage: first, name: "Geometry"))
    try await a.editLibrary(.newPage(id: second, book: book, name: "Circles"))
    try await waitFor { b.library.visible(second) }
    await a.navigate(to: first)
    await b.navigate(to: second)
    try await waitFor { a.syncStatus == "Synced" && b.syncStatus == "Synced" }
    a.stopSync()
    a.setText("Offline first page")
    a.changeInk(SampleInk.parabola())
    b.setText("Online second page")
    try await waitFor { a.canNavigate && b.canNavigate }
    let strokeIDs = Set(a.page.drawing.strokes.map(\.id))
    let source = a.page.selection(strokeIDs)
    let math = Annotation(pageID: first, source: source, kind: .formula, content: "y=x^2", model: "fixture")
    try await a.apply(.insert(math, reviewed: source))
    try #require(try PageStore.hasPending(at: left.url(first)))
    await a.navigate(to: second)
    try await waitFor { a.page.text == "Online second page" && a.syncStatus == "Synced" }
    #expect(a.page.drawing.strokes.isEmpty && a.page.annotations.isEmpty)
    #expect(try !PageStore.hasPending(at: left.url(first)))
    await b.navigate(to: first)
    try await waitFor { b.page.text == "Offline first page" && b.page.annotations[math.id] != nil }
    #expect(Set(b.page.drawing.strokes.map(\.id)) == strokeIDs)
    #expect(math.anchor(in: b.page) != nil)
    try await a.editLibrary(.rename(first, "Lines"))
    try await a.editLibrary(.move(second, by: -1))
    try await waitFor { b.library.pages(in: book).map(\.name) == ["Circles", "Lines"] }
    b.beginStroke()
    try await a.editLibrary(.trash(book, true))
    try await waitFor { !b.library.visible(first) }
    #expect(b.pageVisible && !b.canNavigate)
    b.changeInk(b.page.drawing.appending(SampleInk.parabola()))
    let count = b.page.drawing.strokes.count
    b.endStroke()
    try await waitFor { !b.pageVisible }
    try await a.editLibrary(.trash(book, false))
    try await waitFor { b.pageVisible }
    #expect(b.page.text == "Offline first page")
    #expect(b.page.annotations[math.id]?.content == "y=x^2")
    await a.navigate(to: first)
    try await waitFor { a.page.drawing.strokes.count == count && a.syncStatus == "Synced" }
    let code = try String(contentsOfFile: file, encoding: .utf8)
    _ = try Invitation.save(code, directory: left.root)
    let saved = left.root.appending(path: "Doodle.doodlepair")
    let unreachable = try Invitation.updatedCode(in: left.root, host: "127.0.0.1", port: "1")
    await #expect(throws: (any Error).self) { try await a.connectRelay(unreachable) }
    #expect(try String(contentsOf: saved, encoding: .utf8) == code)
    #expect(a.pairing?.port == pair.port)
    let alternate = try Invitation.updatedCode(in: left.root, host: "LOCALHOST", port: String(pair.port))
    a.togglePause()
    try await a.connectRelay(alternate)
    #expect(a.paused && a.syncStatus == "Paused")
    #expect(a.pairing?.host == "localhost" && a.location.folder == left.folder)
    #expect(try Pairing(String(contentsOf: saved, encoding: .utf8)).host == "localhost")
    #expect(a.currentID == first && a.page.drawing.strokes.count == count)
    a.togglePause()
    try await waitFor { a.syncStatus == "Synced" }
    var box = TextBlock(placement: .init(x: 270, y: 500), text: "Velocity")
    a.editBlock(box, on: first)
    try await waitFor { b.page.textBlocks[box.id] == box && a.canNavigate }
    box.text += " in m/s"
    b.editBlock(box, on: first)
    try await waitFor { a.page.textBlocks[box.id] == box && b.canNavigate }
    await a.replay(undo: true)
    #expect(a.blockedUndo && a.page.textBlocks[box.id] == box)
    await b.replay(undo: true)
    try await waitFor { a.page.textBlocks[box.id]?.text == "Velocity" }
    #expect(a.page.drawing.strokes.count == count && a.page.annotations[math.id] != nil)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DOODLE_M4_TEST_PAIR"] != nil))
@MainActor func offlineWorkbookSync() async throws {
    let invitation = try #require(ProcessInfo.processInfo.environment["DOODLE_M4_TEST_PAIR"])
    let pairing = try Pairing(String(contentsOfFile: invitation, encoding: .utf8))
    try #require(pairing.host == "127.0.0.1")
    let left = LibraryLocation(root: URL.temporaryDirectory.appending(path: UUID().uuidString), pairing: pairing)
    let right = LibraryLocation(root: URL.temporaryDirectory.appending(path: UUID().uuidString), pairing: pairing)
    let a = Editor(), b = Editor()
    defer { a.stopSync(); b.stopSync() }
    func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<800 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw SyncError.missingSequence
    }
    await a.openLibrary(left)
    await b.openLibrary(right)
    try await waitFor { a.syncStatus == "Synced" && b.syncStatus == "Synced" }
    let file = left.root.appending(path: "Workbook.pdf")
    var rect = CGRect(x: 0, y: 0, width: 500, height: 630)
    let context = try #require(CGContext(file as CFURL, mediaBox: &rect, nil))
    for i in 1...100 {
        context.beginPDFPage(nil)
        context.fill(CGRect(x: i, y: 30, width: 60, height: 20))
        context.endPDFPage()
    }
    context.closePDF()
    let first = try await a.importPDF(file)
    await a.navigate(to: first)
    try await waitFor { a.syncStatus == "Synced" && b.library.visible(first) }
    let book = a.currentBook
    let last = try #require(a.pages.last?.id)
    let source = try #require(a.background?.source)
    #expect(a.pages.count == 100)
    #expect(!FileManager.default.fileExists(atPath: source.url(in: right.assets).path))
    b.togglePause()
    await b.navigate(to: a.pages[1].id)
    #expect(b.paused && !b.available)
    #expect(throws: PDFExportError.self) { try PDFSelection(editor: b, whole: true) }
    b.setText("No writing on an uncached page")
    #expect(b.page.text.isEmpty)
    await b.navigate(to: Library.firstPage)
    b.togglePause()
    try await waitFor { b.syncStatus == "Synced" }
    await a.navigate(to: last)
    a.setText("Answer")
    a.changeInk(SampleInk.parabola())
    try await waitFor { a.canNavigate && a.syncStatus == "Synced" }
    let start = ContinuousClock.now
    b.download(book, enabled: true)
    try await waitFor { b.syncStatus == "Synced" && b.library.pages(in: book).allSatisfy(b.offline.available) }
    print("Offline workbook: 100 pages in \(start.duration(to: .now))")
    #expect(try Data(contentsOf: source.url(in: right.assets)) == Data(contentsOf: file))
    #expect(!FileManager.default.fileExists(atPath: right.url(first).path))
    a.setText("Updated answer")
    a.changeInk(a.page.drawing.appending(SampleInk.parabola()))
    let expected = a.page.drawing.strokes.map(\.id)
    try await waitFor { a.canNavigate && a.syncStatus == "Synced" }
    // Ensure the writer has a durable receipt before refreshing the other
    // device, even if the UI hasn't observed the sending event yet.
    for _ in 0..<250 {
        if try !PageStore.hasPending(at: left.url(last)) { break }
        try await Task.sleep(for: .milliseconds(20))
    }
    try #require(try !PageStore.hasPending(at: left.url(last)))
    b.download(book, enabled: true)
    try await waitFor { b.syncStatus == "Synced" && b.offline.checked.contains(last) }
    b.stopSync()
    a.stopSync()
    let reopened = Editor()
    defer { reopened.stopSync() }
    UserDefaults.standard.set(true, forKey: right.pauseKey)
    await reopened.openLibrary(right, selecting: last)
    #expect(reopened.paused && reopened.available && reopened.offline.books.contains(book))
    #expect(reopened.page.text == "Updated answer" && reopened.page.drawing.strokes.map(\.id) == expected)
    #expect(reopened.background?.number == 100)
    await reopened.navigate(to: first)
    #expect(reopened.available && reopened.page.text.isEmpty && reopened.background?.number == 1)

    // A printed exercise can receive an offline note before either side has
    // written a stroke. Sync it to a second editor and revise the same pin.
    let sheet = try #require(reopened.background)
    let region = try #require(PDFRegion(background: sheet, rect: CGRect(x: 50, y: 808, width: 120, height: 60)))
    let note = Annotation(pageID: reopened.page.id, region: region, kind: .formula, content: "x=2", model: "fixture")
    try await reopened.apply(.insertPDF(note, reviewed: region))
    await a.navigate(to: first)
    reopened.togglePause()
    try await waitFor { a.page.annotations[note.id] == note && a.syncStatus == "Synced" }
    try await a.apply(.revise(note, latex: "x=1+1"))
    try await a.editLibrary(.move(first, by: 1))
    try await waitFor {
        reopened.currentIndex == 1 && reopened.page.annotations[note.id]?.content == "x=1+1"
    }
    #expect(reopened.page.annotations[note.id]?.anchor(in: reopened.page) == region.rect)
    #expect(reopened.background == sheet && reopened.page.drawing.strokes.isEmpty)
    await a.replay(undo: true)
    try await waitFor { reopened.page.annotations[note.id] == note }
}

extension HostTests {
    @MainActor func testAnnotatedPDFExport() async throws {
        let route = LibraryLocation(root: URL.temporaryDirectory.appending(path: UUID().uuidString), pairing: nil)
        let editor = Editor()
        await editor.openLibrary(route)
        let source = route.root.appending(path: "Practice.pdf")
        var rect = CGRect(x: 0, y: 0, width: 480, height: 560)
        let pdf = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &rect, nil))
        for number in 1...100 {
            pdf.beginPDFPage(nil)
            PageArtwork.text("Practice \(number)", in: CGRect(x: 248, y: 480, width: 212, height: 48), context: pdf)
            pdf.setFillColor(red: 0, green: 0.5, blue: 0.45, alpha: 1)
            pdf.fill(CGRect(x: 24, y: 464, width: 432, height: 3))
            pdf.endPDFPage()
        }
        pdf.closePDF()
        let original = try Data(contentsOf: source)
        let id = try await editor.importPDF(source)
        await editor.navigate(to: id)
        let last = try XCTUnwrap(editor.pages.last?.id)
        editor.setText("My notes · 手写笔记")
        editor.changeInk(SampleInk.parabola())
        for _ in 0..<200 where !editor.canNavigate { try await Task.sleep(for: .milliseconds(10)) }
        let drawing = editor.page.drawing
        let math = Annotation(pageID: id, source: drawing, kind: .formula, content: #"y=\frac{x^2}{2}"#, model: "fixture")
        try await editor.apply(.insert(math, reviewed: drawing))
        let explanation = Annotation(pageID: id, source: drawing, kind: .explanation,
            content: "**Example**\n\nConsider $x^2$." + String(repeating: "\n\nFollow the steps below.", count: 25) + "\n\nFinal answer.", model: "fixture")
        try await editor.apply(.insert(explanation, reviewed: drawing))
        try await editor.editLibrary(.move(last, by: -1))
        try await editor.editLibrary(.trash(editor.pages[1].id, true))
        await editor.navigate(to: last)
        let single = try await PDFSelection(editor: editor, whole: false).pdf()
        let singleDoc = try XCTUnwrap(PDFKit.PDFDocument(data: single))
        XCTAssertEqual(singleDoc.pageCount, 1)
        XCTAssertTrue(singleDoc.string?.contains("Practice 100") == true)
        editor.setText(String(repeating: "Notes on the last exercise.\n", count: 45) + "End of notes.")
        for _ in 0..<200 where !editor.canNavigate { try await Task.sleep(for: .milliseconds(10)) }
        let overflow = try await PDFSelection(editor: editor, whole: false).pdf()
        let continued = try XCTUnwrap(PDFKit.PDFDocument(data: overflow))
        XCTAssertGreaterThan(continued.pageCount, 1)
        XCTAssertTrue(continued.string?.contains("End of notes.") == true)
        editor.setText("")
        for _ in 0..<200 where !editor.canNavigate { try await Task.sleep(for: .milliseconds(10)) }
        let data = try await PDFSelection(editor: editor, whole: true).pdf()
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "Annotated workbook"
        attachment.lifetime = .keepAlways
        add(attachment)
        let document = try XCTUnwrap(PDFKit.PDFDocument(data: data))
        let text = document.string ?? ""
        XCTAssertGreaterThan(document.pageCount, 100)
        XCTAssertTrue(text.contains("My notes"))
        XCTAssertTrue(text.contains("AI formula"))
        XCTAssertTrue(text.contains("Final answer."))
        XCTAssertTrue(document.page(at: document.pageCount - 2)?.string?.contains("Practice 100") == true)
        XCTAssertTrue(document.page(at: document.pageCount - 1)?.string?.contains("Practice 99") == true)
        XCTAssertTrue(document.page(at: document.pageCount - 3)?.string?.contains("Practice 98") == true)
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: route.url(editor.pages[20].id).path))
    }
}

@Test func pdfDetailBounds() {
    let viewport = CGRect(x: 397, y: 483, width: 150, height: 120)
    #expect(PDFDetail.visible(in: viewport, scale: 2).isEmpty)
    let tiles = PDFDetail.visible(in: viewport, scale: 5.1)
    #expect(tiles.count == 1)
    #expect(tiles.first?.rect.contains(viewport) == true)
    #expect(tiles.first?.scale == 6)
}

@Test @MainActor func pdfQuestionUsesOnlyReviewedPixels() async throws {
    let route = LibraryLocation(root: URL.temporaryDirectory.appending(path: UUID().uuidString), pairing: nil)
    let editor = Editor()
    await editor.openLibrary(route)
    let file = route.root.appending(path: "Private Workbook.pdf")
    var box = PDFBackground.surface
    let context = try #require(CGContext(file as CFURL, mediaBox: &box, nil))
    context.beginPDFPage(nil)
    context.setFillColor(gray: 0, alpha: 1)
    context.fill(CGRect(x: 105, y: 730, width: 100, height: 40))
    context.fill(CGRect(x: 87, y: 730, width: 13, height: 40))
    context.endPDFPage()
    context.beginPDFPage(nil)
    context.endPDFPage()
    context.closePDF()
    await editor.navigate(to: try await editor.importPDF(file))
    let pdf = try #require(editor.background)
    let rect = PDFRegionPicker.crop(from: CGPoint(x: 280.7, y: 201.4), to: CGPoint(x: 99.1, y: 99.1))
    #expect(rect == CGRect(x: 100, y: 100, width: 180, height: 101))
    let region = try #require(PDFRegion(background: pdf, rect: rect))
    let clean = try InkSnapshot(page: editor.page, background: pdf, folder: route.assets, region: region)
    editor.setText("private draft")
    editor.editBlock(TextBlock(placement: .init(x: 104, y: 104), text: "private draft"), on: editor.page.id)
    try #require(try InkSnapshot(page: editor.page, background: pdf, folder: route.assets, region: region).png == clean.png)
    editor.changeInk(SampleInk.parabola())
    for _ in 0..<200 where !editor.canNavigate { try await Task.sleep(for: .milliseconds(10)) }
    let snap = try InkSnapshot(page: editor.page, background: pdf, folder: route.assets, region: region)
    #expect(snap.includesHandwriting && snap.png != clean.png)
    #expect(snap.paperOnly.png == clean.png && snap.paperOnly.drawing.strokes.isEmpty)
    #expect(snap.drawing.strokes.count < editor.page.drawing.strokes.count)
    var changed = editor.page
    changed.drawing = PKDrawing()
    #expect(!snap.canAttach(to: changed, background: pdf))
    #expect(snap.paperOnly.canAttach(to: changed, background: pdf))
    let all = SampleInk.parabola()
    let outside = all.strokes.filter { !$0.renderBounds.intersects(rect) }
    changed.drawing = editor.page.drawing.appending(PKDrawing(strokes: outside))
    #expect(snap.canAttach(to: changed, background: pdf))
    let extra = try InkSnapshot(page: changed, background: pdf, folder: route.assets, region: region)
    #expect(extra.png == snap.png)
    #expect(snap.preview.width == 720 && snap.preview.height == 404)
    #expect(snap.canAttach(to: editor.page, background: pdf))
    let gray = try #require(CGContext(data: nil, width: 180, height: 101, bitsPerComponent: 8, bytesPerRow: 180,
                                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
    gray.draw(snap.preview, in: CGRect(x: 0, y: 0, width: 180, height: 101))
    let pixel = try #require(gray.data?.assumingMemoryBound(to: UInt8.self))
    #expect(pixel[40 * 180] > 240 && pixel[40 * 180 + 10] < 20 && pixel[40 * 180 + 112] > 240)

    let vault = DeviceKey(account: UUID().uuidString)
    let keys = try await vault.change(.add(name: "Fixture", secret: UUID().uuidString, remember: false), from: vault.list())
    let client = OpenAI(vault: vault) { request in
        let data = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let messages = try #require(body["input"] as? [[String: Any]])
        let content = try #require(messages.first?["content"] as? [[String: String]])
        #expect(messages.count == 1 && content.count == 2)
        #expect(content.last?["image_url"] == "data:image/png;base64," + snap.png.base64EncodedString())
        #expect(body["store"] as? Bool == false)
        for token in ["private draft", "Private Workbook", pdf.source.digest, snap.pageID.uuidString] {
            #expect(data.range(of: Data(token.utf8)) == nil)
        }
        return (try simulatedResponse(#"{"explanation":"Slope equals two."}"#), 200)
    }
    let answer = try await client.explain(png: snap.png, question: "Solve.", using: keys)
    let note = Annotation(pageID: snap.pageID, region: region, kind: .explanation, content: answer, model: "fixture")
    try await editor.apply(.insertPDF(note, reviewed: region, ink: snap.drawing))
    let exported = try await PDFSelection(editor: editor, whole: false).pdf()
    #expect(PDFKit.PDFDocument(data: exported)?.string?.contains(answer) == true)
    await editor.navigate(to: editor.pages[1].id)
    #expect(!snap.canAttach(to: editor.page, background: editor.background))
    await #expect(throws: PageError.staleEdit) { try await editor.apply(.insertPDF(note, reviewed: region, ink: snap.drawing)) }
}

@Test @MainActor func coloredInkSurvivesSyncMoveAndPDFExport() async throws {
    func line(y: CGFloat, size: CGFloat, ink: PKInk) -> PKStroke {
        let points = (0...10).map { i in
            PKStrokePoint(location: CGPoint(x: 90 + 12 * CGFloat(i), y: y), timeOffset: Double(i) * 0.01,
                          size: CGSize(width: size, height: size), opacity: 1, force: 0.7,
                          azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: Date()))
    }
    let pen = line(y: 100, size: 6, ink: PKInk(.pen, color: .blue))
    let marker = line(y: 180, size: 28, ink: PKInk(.marker, color: .yellow))
    let room = UUID(), remote = database()
    let a = try PageStore(url: database(), room: room)
    let b = try PageStore(url: remote, room: room)
    var page = await a.load()
    page.drawing = PKDrawing(strokes: [pen, marker])
    for sequence in 1...2 {
        if sequence == 2 { page.drawing = page.moving([marker.id], by: CGSize(width: 0, height: 25)) }
        page.revision = try await a.commit(page)
        let packet = try #require(try await a.pending().first)
        try await b.receive(packet, sequence: sequence)
        try await a.receive(packet, sequence: sequence)
    }
    let copy = try await PageStore(url: remote, room: room).load()
    let strokes = copy.drawing.strokes
    #expect(strokes.map(\.id) == [pen.id, marker.id])
    #expect(strokes.map(\.ink.inkType) == [.pen, .marker])
    #expect(strokes.map { $0.path[0].size.width } == [6, 28])
    #expect(strokes.last?.transform.ty == 25)
    let route = LibraryLocation(root: URL.temporaryDirectory.appending(path: UUID().uuidString), pairing: nil)
    let editor = Editor()
    await editor.openLibrary(route)
    editor.changeInk(copy.drawing)
    for _ in 0..<200 where !editor.canNavigate { try await Task.sleep(for: .milliseconds(10)) }
    let exported = try await PDFSelection(editor: editor, whole: false).pdf()
    let pdf = PDFKit.PDFDocument(data: exported)
    let sheet = try #require(pdf?.page(at: 0)?.pageRef)
    let bitmap = try #require(CGContext(data: nil, width: 768, height: 1024, bitsPerComponent: 8,
        bytesPerRow: 768 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    bitmap.drawPDFPage(sheet)
    let pixels = try #require(bitmap.data?.assumingMemoryBound(to: UInt8.self))
    let blue = (768 * (128 + 100) + 150) * 4
    let yellow = (768 * (128 + 205) + 150) * 4
    #expect(pixels[blue] < 100 && pixels[blue + 2] > 160)
    #expect(pixels[yellow] > 180 && pixels[yellow + 1] > 180 && pixels[yellow + 2] < 235)
}

@Test @MainActor func textBoxUndoAndExport() async throws {
    let route = LibraryLocation(root: URL.temporaryDirectory.appending(path: UUID().uuidString), pairing: nil)
    let editor = Editor()
    await editor.openLibrary(route)
    let page = editor.page.id
    func saved() async throws {
        for _ in 0..<200 where !editor.canNavigate { try await Task.sleep(for: .milliseconds(10)) }
        try #require(editor.canNavigate)
    }
    editor.setText("Heading")
    var box = TextBlock(placement: .init(x: 72, y: 125), text: "Velocity")
    let session = UUID()
    editor.editBlock(box, on: page, group: session)
    box.text += " in m/s"
    editor.editBlock(box, on: page, group: session)
    try await saved()
    await editor.replay(undo: true)
    try await saved()
    #expect(editor.page.visibleBlocks.isEmpty && editor.page.text == "Heading")
    await editor.replay(undo: false)
    try await saved()
    #expect(editor.page.visibleBlocks == [box])
    let long = TextBlock(placement: .init(x: 170, y: 847),
                         text: String(repeating: "Exercise notes ", count: 20) + "Last line")
    editor.editBlock(long, on: page)
    var removed = TextBlock(placement: .init(x: 10, y: 10), text: "Removed")
    editor.editBlock(removed, on: page)
    removed.deleted = true
    editor.editBlock(removed, on: page)
    try await saved()
    let data = try await PDFSelection(editor: editor, whole: false).pdf()
    let pdf = PDFKit.PDFDocument(data: data)
    let text = try #require(pdf?.string)
    #expect(pdf?.pageCount == 2)
    #expect(text.contains("Heading") && text.contains("Velocity in m/s") && text.contains("Last line"))
    #expect(!text.contains("Removed"))
}
