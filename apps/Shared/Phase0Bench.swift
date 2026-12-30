#if PHASE0_BENCH
import DoodleKit
import PencilKit
import SwiftUI
import QuartzCore
import Darwin
import SQLite3

private func wall() -> Double { Date().timeIntervalSince1970 * 1000 }
private func elapsed() -> Double { CACurrentMediaTime() * 1000 }
private func peak() -> Int64 {
    var info = rusage()
    getrusage(RUSAGE_SELF, &info)
    return Int64(info.ru_maxrss)
}

private enum BenchError: Error { case timeout, missingPair, invalidRun }

/// Each UDP sample bounds the Mac clock offset by half an RTT plus clock quantization.
private func probes(_ host: String) throws -> [String] {
    let fd = socket(AF_INET, SOCK_DGRAM, Int32(IPPROTO_UDP))
    guard fd >= 0 else { throw BenchError.invalidRun }
    defer { close(fd) }
    var interval = timeval(tv_sec: 1, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &interval, socklen_t(MemoryLayout<timeval>.size))
    var peer = sockaddr_in()
    peer.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    peer.sin_family = sa_family_t(AF_INET)
    peer.sin_port = UInt16(18791).bigEndian
    guard inet_pton(AF_INET, host, &peer.sin_addr) == 1 else { throw BenchError.invalidRun }
    let status = withUnsafePointer(to: &peer) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard status == 0 else { throw BenchError.invalidRun }
    var log = [String]()
    for _ in 0..<50 {
        let token = UInt64(0x5030434c) << 32 | UInt64(UInt32.random(in: .min ... .max))
        var out = [token.bigEndian, UInt64(0)]
        var input = [UInt64](repeating: 0, count: 2)
        let start = wall()
        let sent = send(fd, &out, 16, 0)
        // A delayed reply must not shift the matching of all later probes.
        var matched = false
        while sent == 16 && wall() - start < 1000 {
            let got = recv(fd, &input, 16, 0)
            if got < 0 { break }
            if got == 16 && input[0] == out[0] { matched = true; break }
        }
        let end = wall()
        if matched && end - start < 1000 {
            log.append("clock \(start) \(end) \(Double(bitPattern: input[1]))")
        } else { log.append("lost") }
        usleep(12000)
    }
    return log
}

/// A display-link timestamp after renderer readiness estimates presentation.
/// Timeouts are explicit missing samples and never counted as fast frames.
@MainActor final class FrameProbe: NSObject {
    static let shared = FrameProbe()
    var gaps = [Double]()
    var last: Double?
    var frame: Double?
    var kind = ""
    var expected = 0
    private var readyAt: Double?
    private var link: CADisplayLink?

    func start() {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = true
        link = CADisplayLink(target: self, selector: #selector(tick))
        #else
        link = NSScreen.main?.displayLink(target: self, selector: #selector(tick))
        #endif
        link?.add(to: .main, forMode: .common)
    }

    func stop() {
        link?.invalidate()
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
    }

    func arm(_ type: String, _ count: Int) {
        frame = nil
        readyAt = nil
        kind = type
        expected = count
    }

    func ready(_ type: String, count: Int = 0) {
        guard type == kind, count == expected, readyAt == nil else { return }
        readyAt = CACurrentMediaTime()
    }

    @objc private func tick(_ sender: CADisplayLink) {
        let t = elapsed()
        if let last { gaps.append(t - last) }
        last = t
        if let readyAt, frame == nil, sender.timestamp >= readyAt {
            frame = wall() - (CACurrentMediaTime() - sender.timestamp) * 1000
        }
    }
}

private func stroke(_ n: Int) -> PKStroke {
    let x = CGFloat(n % 32) * 21 + 28
    let y = CGFloat((n / 32) % 32) * 18 + 26
    let points: [PKStrokePoint] = (0..<12).map { i in
        PKStrokePoint(location: CGPoint(x: x + CGFloat(i), y: y + 5 * sin(CGFloat(i) / 3)),
                      timeOffset: Double(i) * 0.006, size: CGSize(width: 2, height: 2),
                      opacity: 1, force: 0.7, azimuth: 0, altitude: .pi / 2)
    }
    return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
}

@MainActor @Observable private final class Trial {
    let editor = Editor()
    var status = "Preparing isolated benchmark…"
    let probe = FrameProbe.shared
    private var log: FileHandle?
    private var latest: Page?
    private var connected = false
    private var network: Task<Void, Never>?
    private var error = false
    var appendLayer = PKDrawing()
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    func record(_ line: String) {
        try? log?.write(contentsOf: Data((line + "\n").utf8))
        #if os(macOS)
        try? FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8))
        #endif
    }

    func run() async {
        let env = ProcessInfo.processInfo.environment
        guard let run = env["P0_RUN"], UUID(uuidString: run) != nil else {
            status = "Launch with the Phase 0 test runner."
            return
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            #if os(iOS)
            let output = URL.documentsDirectory.appending(path: run + ".txt")
            try Data().write(to: output, options: .withoutOverwriting)
            log = try FileHandle(forWritingTo: output)
            #endif
            record("start \(wall())")
            probe.start()
            defer { probe.stop(); network?.cancel() }
            try await Task.sleep(for: .seconds(1))
            if env["P1_SCAN"] == "1" {
                try await scan(run)
            } else if env["P1_RECOVERY"] == "1" {
                try await recovery()
            } else if env["P1_COUNT"] != nil {
                try await baseline(env)
            } else {
                #if os(macOS)
                let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
                #else
                let input = URL.cachesDirectory.appending(path: run + ".doodlepair")
                guard let text = try? String(contentsOf: input, encoding: .utf8) else { throw BenchError.missingPair }
                #endif
                let pair = try Pairing(text)
                if env["P0_SCALE"] != nil { try await scale(pair, env: env) }
                else { try await propagation(pair, count: Int(env["P0_COUNT"] ?? "") ?? 100) }
            }
            record("done \(wall())")
            status = "Benchmark complete"
        } catch {
            status = "Test stopped"
            record("failed \(String(describing: type(of: error))) \((error as NSError).code)")
        }
        try? log?.close()
        #if os(macOS)
        NSApplication.shared.terminate(nil)
        #endif
    }

    private func wait(_ seconds: Double = 20, until: () -> Bool) async throws {
        let end = elapsed() + seconds * 1000
        while !until() {
            guard !error, elapsed() < end else { throw BenchError.timeout }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private func connectStore(_ store: PageStore, _ pair: Pairing) {
        connected = false
        network = Task { [weak self] in
            await SyncSession(store: store, pairing: pair) { [weak self] event in
                await self?.handle(event)
            }.run()
        }
    }

    private func handle(_ event: SyncEvent) {
        switch event {
        case .received(let page): latest = page
        case .synced: connected = true
        case .rejected, .historyMismatch: error = true
        default: break
        }
    }

    private func calibrate(_ host: String) async throws {
        #if os(iOS)
        let batch = try await Task.detached { try probes(host) }.value
        for line in batch { record(line) }
        #endif
    }

    private func propagation(_ pair: Pairing, count: Int) async throws {
        let store = try PageStore(url: folder.appending(path: "timeline.sqlite"), room: pair.room)
        connectStore(store, pair)
        try await wait(45) { connected }
        try await calibrate(pair.host)
        #if os(iOS)
        let parity = 1
        #else
        let parity = 0
        #endif
        // Two warm-up edits establish readiness before either side is measured.
        for n in 1...(count * 4 + 2) {
            let type = n <= 2 || (n - 3) % 4 >= 2 ? "text" : "ink"
            status = "Phase 0 · \(n) / \(count * 4 + 2)"
            if n % 2 == parity {
                var page = await store.load()
                guard page.revision == n - 1 else { throw BenchError.invalidRun }
                if type == "ink" { page.drawing.strokes.append(stroke(page.drawing.strokes.count)) }
                else { page.text = "Edit \(n)" }
                let commit = try await Task.detached {
                    let rev = try await store.commit(page)
                    return (rev, wall())
                }.value
                record("commit \(n) \(type) \(commit.1)")
                editor.showFixture(await store.load())
            } else {
                try await wait(90) { latest?.revision == n }
                guard let page = latest else { throw BenchError.invalidRun }
                probe.arm(type, type == "ink" ? page.drawing.strokes.count : 0)
                record("arrive \(n) \(type) \(wall())")
                editor.showFixture(page)
                do { try await wait(1) { probe.frame != nil } }
                catch { record("miss \(n) \(type)") }
                if let t = probe.frame { record("frame \(n) \(type) \(t)") }
                try await Task.sleep(for: .milliseconds(26))
            }
        }
        let end = count * 4 + 2
        try await waitForReceipt(store, end)
        network?.cancel()
        await network?.value
        network = nil
        try await calibrate(pair.host)

        // Both original sessions are closed. Each branch starts at the same
        // frontier. Add text at opposite ends and different ink while offline.
        status = "Reopening independent offline edits"
        var branch = await store.load()
        guard branch.revision == end else { throw BenchError.invalidRun }
        let baseText = branch.text
        let oldIDs = Set(branch.drawing.strokes.map(\.id))
        #if os(iOS)
        branch.text = "Pad " + baseText
        #else
        branch.text = baseText + " Mac"
        #endif
        let extra = stroke(400 + parity)
        branch.drawing.strokes.append(extra)
        try await store.commit(branch)
        let url = folder.appending(path: "timeline.sqlite")
        let reopened = try await Task.detached { try PageStore(url: url, room: pair.room) }.value
        let recovered = await reopened.load()
        guard recovered.text == branch.text, recovered.drawing.strokes.last?.id == extra.id,
              try await reopened.pending().count == 1 else { throw BenchError.invalidRun }
        record("offline " + String(recovered.revision))
        try await Task.sleep(for: .seconds(2))
        let reconnect = elapsed()
        connectStore(reopened, pair)
        try await waitForReceipt(reopened, end + 2)
        let merged = await reopened.load()
        let ids = Set(merged.drawing.strokes.map(\.id))
        guard oldIDs.isSubset(of: ids), ids.count == oldIDs.count + 2, ids.count == merged.drawing.strokes.count,
              merged.text == "Pad " + baseText + " Mac", try await reopened.pending().isEmpty
        else { throw BenchError.invalidRun }
        record("merged \(merged.revision) \(ids.count) \(elapsed() - reconnect)")
        editor.showFixture(merged)
    }

    private func waitForReceipt(_ store: PageStore, _ seq: Int) async throws {
        let deadline = elapsed() + 120000
        while try await store.cursor() < seq {
            guard elapsed() < deadline, !error else { throw BenchError.timeout }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private func history(_ url: URL) -> Int64 {
    var db: OpaquePointer?
    guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return -1 }
    defer { sqlite3_close(db) }
    var statement: OpaquePointer?
    defer { sqlite3_finalize(statement) }
    guard sqlite3_prepare_v2(db, "SELECT sum(length(payload)) FROM commits", -1, &statement, nil) == SQLITE_OK,
          sqlite3_step(statement) == SQLITE_ROW else { return -1 }
    return sqlite3_column_int64(statement, 0)
}

private extension Trial {
    func scale(_ pair: Pairing, env: [String:String]) async throws {
        let url = folder.appending(path: "scale.sqlite")
        let maxCount = Int(env["P0_SCALE"] ?? "") ?? 50000
        let vault = DeviceKey(account: UUID().uuidString)
        let selection = try await vault.change(.add(name: "Fixture", secret: UUID().uuidString, remember: false),
                                               from: vault.list())
        let mock = OpenAI(vault: vault) { _ in
            try await Task.sleep(for: .seconds(600))
            throw CancellationError()
        }
        for size in [1000, 10000, 50000] where size <= maxCount {
            status = "Preparing \(size) strokes"
            editor.showFixture(Page())
            latest = nil
            record("seed \(size) \(peak())")
            try await Task.detached {
                let db = try PageStore(url: url, room: pair.room)
                var page = await db.load()
                while page.drawing.strokes.count < size {
                    let n = page.drawing.strokes.count
                    let limit = min(n + 3000, size)
                    page.drawing.strokes.append(contentsOf: (n..<limit).map(stroke))
                    page.revision = try await db.commit(page)
                }
            }.value
            let start = elapsed()
            let db = try await Task.detached { try PageStore(url: url, room: pair.room) }.value
            var page = await db.load()
            let load = elapsed() - start
            probe.arm("ink", size)
            editor.showFixture(page)
            try? await wait(8) { probe.frame != nil }
            record("open \(size) \(load) \(probe.frame == nil ? -1 : elapsed() - start) \(peak()) \(history(url))")
            var modes = ["off", "on", "ai", "sustain"]
            if env["P0_OVERLAY"] == "1" { modes = ["off", "on", "overlay"] }
            for mode in modes {
                if mode == "sustain" && size != 1000 { continue }
                status = "\(size) strokes · \(mode)"
                if mode == "on" {
                    let t = elapsed()
                    connectStore(db, pair)
                    try await waitForReceipt(db, page.revision)
                    record("reconnect \(size) \(elapsed() - t)")
                }
                var request: Task<String, Error>?
                if mode == "ai" {
                    let sample = try InkSnapshot(page: page, selected: Set(page.drawing.strokes.prefix(8).map(\.id)))
                    request = Task { try await mock.explain(png: sample.png, question: "Explain", using: selection) }
                }
                try await Task.sleep(for: .milliseconds(400))
                probe.gaps = []
                let before = history(url)
                let began = elapsed()
                var samples = [Double]()
                repeat {
                    let t = elapsed()
                    let next = stroke(page.drawing.strokes.count)
                    page.drawing.strokes.append(next)
                    // Synthetic append-only comparison. Keep the static layer in place.
                    if mode == "overlay" { appendLayer.strokes.append(next) }
                    else { editor.showFixture(page) }
                    page.revision = try await db.commit(page)
                    samples.append(elapsed() - t)
                    let delay = max(0, 160 - (elapsed() - t))
                    try await Task.sleep(for: .milliseconds(delay))
                } while mode == "sustain" ? elapsed() - began < 60000 : samples.count < 12
                let duration = elapsed() - began
                let gaps = probe.gaps
                request?.cancel()
                if let request { _ = await request.result }
                let bytes = (history(url) - before) / Int64(samples.count)
                func p95(_ values: [Double]) -> Double {
                    values.isEmpty ? -1 : values.sorted()[Int(ceil(Double(values.count) * 0.95)) - 1]
                }
                record("mode \(size) \(mode) \(samples.count) \(duration) \(p95(samples)) \(gaps.count) \(p95(gaps)) \(gaps.max() ?? -1) \(gaps.filter { $0 > 50 }.count) \(peak()) \(bytes) \(history(url))")
                if mode != "off" { try await waitForReceipt(db, page.revision) }
            }
            appendLayer = PKDrawing()
            network?.cancel()
            await network?.value
            network = nil
        }
    }
}

struct BenchmarkView: View {
    @State private var trial = Trial()
    var body: some View {
        VStack {
            Text(trial.status).font(.headline).padding(8)
            #if os(iOS)
            if ProcessInfo.processInfo.environment["P1_SCAN"] == "1" {
                if trial.editor.ready, trial.editor.background != nil {
                    PadViewport(editor: trial.editor).id(trial.editor.page.id).allowsHitTesting(false)
                }
            } else {
                Sheet(editor: trial.editor).allowsHitTesting(false)
                    .scaleEffect(0.70, anchor: .top)
                    .frame(height: Page.size.height * 0.70, alignment: .top)
            }
            #else
            Sheet(editor: trial.editor)
                #if os(macOS)
                .overlay(alignment: .bottom) {
                    if !trial.appendLayer.strokes.isEmpty {
                        InkPreview(drawing: trial.appendLayer).frame(height: Page.size.height - Page.textHeight)
                    }
                }
                #endif
                .allowsHitTesting(false)
                .scaleEffect(0.70, anchor: .top)
                .frame(height: Page.size.height * 0.70, alignment: .top)
            #endif
            Spacer(minLength: 0)
        }.task { await trial.run() }
    }
}

/// Only compiled into the separate measurement build. Count finished renders
/// for the current source page, so a page turn cannot satisfy the next sample.
@MainActor enum ScanProbe {
    static var base: PDFBackground?
    static var tiles = Set<PDFDetail>()
    static var displayScale: CGFloat = 0

    static func memory() throws -> String {
        var stats = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw BenchError.invalidRun }
        return "\(stats.phys_footprint) \(stats.ledger_phys_footprint_peak) \(stats.resident_size_peak)"
    }
}

private extension Trial {
    func scan(_ run: String) async throws {
        #if os(macOS)
        // Stream the synthetic fixture into the isolated sandbox before taking
        // the baseline. Never read from the user's notebook or file picker.
        let file = folder.appending(path: run + ".pdf")
        try Data().write(to: file, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: file)
        while let chunk = try FileHandle.standardInput.read(upToCount: 512 * 1024), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
        }
        try output.close()
        #else
        let file = URL.cachesDirectory.appending(path: run + ".pdf")
        #endif
        let location = LibraryLocation(root: folder, pairing: nil)
        await editor.openLibrary(location)
        record("scan baseline \(try ScanProbe.memory())")
        status = "Importing scanned pages…"
        let start = elapsed()
        _ = try await editor.importPDF(file)
        // Import adds a book without navigating away from the initial blank page.
        guard let book = editor.library.items.values.first(where: { $0.background != nil })?.book
        else { throw BenchError.invalidRun }
        let ordered = editor.library.pages(in: book)
        guard ordered.count == 100, let source = ordered.first?.background?.source else { throw BenchError.invalidRun }
        record("scan import \(source.byteCount) \(elapsed()-start) \(try ScanProbe.memory())")
        for (i, item) in ordered.enumerated() {
            status = "Scanned page \(i+1) of \(ordered.count)"
            ScanProbe.base = nil
            ScanProbe.tiles = []
            let t = elapsed()
            await editor.navigate(to: item.id)
            try await wait { ScanProbe.base == item.background }
            let base = elapsed() - t
            if i % 10 == 0 || i == 99 {
                editor.zoom = 3
                #if os(macOS)
                editor.visiblePaperRect = CGRect(x: 26, y: 26, width: 834, height: 1100)
                #endif
                try await wait {
                    let target = PDFDetail.visible(in: self.editor.pdfViewport, scale: 3 * ScanProbe.displayScale)
                    return !target.isEmpty && ScanProbe.tiles.isSuperset(of: target)
                }
                guard let paper = item.background, let region = PDFRegion(background: paper,
                    rect: CGRect(x: 120, y: 155, width: 490, height: 260)) else { throw BenchError.invalidRun }
                let current = editor.page
                let bytes = try await Task.detached {
                    try InkSnapshot(page: current, background: paper, folder: location.assets, region: region).png.count
                }.value
                record("scan zoom \(i+1) \(ScanProbe.tiles.count) \(bytes) \(try ScanProbe.memory())")
            }
            record("scan page \(i+1) \(base) \(try ScanProbe.memory())")
        }
        editor.zoom = 1
        try await Task.sleep(for: .seconds(2))
        record("scan cooled \(try ScanProbe.memory())")
        status = "Exporting scanned pages…"
        let bytes = try await PDFSelection(editor: editor, whole: true).pdf()
        guard let provider = CGDataProvider(data: bytes as CFData), CGPDFDocument(provider)?.numberOfPages == 100
        else { throw BenchError.invalidRun }
        record("scan export \(bytes.count) \(try ScanProbe.memory())")
    }
}

/// One writer and one receiver on the same device. No relay, notebook or key.
private extension Trial {
    func baseline(_ env: [String: String]) async throws {
        guard let count = Int(env["P1_COUNT"] ?? ""), (1...1000).contains(count),
              let dense = Int(env["P1_DENSE"] ?? "12"), (1...1000).contains(dense) else {
            throw BenchError.invalidRun
        }
        for size in [1000, 10000, 50000] {
            status = "Measuring \(size) strokes"
            editor.showFixture(Page())
            let url = folder.appending(path: "\(size).sqlite")
            let room = UUID()
            let seedCount = try await Task.detached {
                let seed = try PageStore(url: url, room: room)
                var page = await seed.load()
                for start in stride(from: 0, to: size, by: 3000) {
                    page.drawing.strokes.append(contentsOf: (start..<min(start + 3000, size)).map(stroke))
                    page.revision = try await seed.commit(page)
                    guard let packet = try await seed.pending().first else { throw BenchError.invalidRun }
                    try await seed.receive(packet, sequence: page.revision)
                }
                return page.revision
            }.value
            // Clone a quiescent SQLite image after checkpointing its journal.
            let peer = folder.appending(path: "peer-\(size).sqlite")
            try await Task.detached {
                var db: OpaquePointer?
                defer { sqlite3_close(db) }
                guard sqlite3_open(url.path, &db) == SQLITE_OK,
                      sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE)", nil, nil, nil) == SQLITE_OK else {
                    throw BenchError.invalidRun
                }
                try FileManager.default.copyItem(at: url, to: peer)
            }.value
            let start = elapsed()
            let writer = try await Task.detached { try PageStore(url: url, room: room) }.value
            var page = await writer.load()
            record("reopen \(size) \(elapsed() - start) \(peak())")
            let receiver = try await Task.detached { try PageStore(url: peer, room: room) }.value
            guard try await receiver.cursor() == seedCount else { throw BenchError.invalidRun }
            let samples = size == 50000 ? dense : count
            for i in 0..<samples {
                for kind in ["ink", "text"] {
                    let t = elapsed()
                    if kind == "ink" { page.drawing.strokes.append(stroke(size + i)) }
                    else { page.text = "Edit \(i)" }
                    let drafted = elapsed()
                    page.revision = try await writer.commit(page)
                    let committed = elapsed()
                    guard let packet = try await writer.pending().first else { throw BenchError.invalidRun }
                    try await writer.receive(packet, sequence: page.revision)
                    let sent = elapsed()
                    guard let applied = try await receiver.receive(packet, sequence: page.revision) else {
                        throw BenchError.invalidRun
                    }
                    let received = elapsed()
                    guard applied.text == page.text, applied.drawing.strokes.count == size + i + 1,
                          applied.drawing.strokes.last?.id == page.drawing.strokes.last?.id else {
                        throw BenchError.invalidRun
                    }
                    record("edit \(size) \(kind) \(i) \(drafted-t) \(committed-drafted) \(received-sent) \(packet.payload.count) \(peak())")
                }
            }
            let final = await receiver.load()
            guard final.drawing.strokes.map(\.id) == page.drawing.strokes.map(\.id),
                  try await writer.pending().isEmpty, try await receiver.pending().isEmpty else {
                throw BenchError.invalidRun
            }
            // Present the same page separately so rendering doesn't pollute store timings.
            for i in 0...min(12, samples) {
                if i > 0 { page.drawing.strokes.append(stroke(size + samples + i)) }
                let n = page.drawing.strokes.count
                probe.arm("ink", n)
                let t = elapsed()
                editor.showFixture(page)
                try await wait(15) { probe.frame != nil }
                record("render \(size) \(i) \(elapsed()-t) \(peak())")
            }
            let drawingPage = page
            let metrics = try await Task.detached { try probeSelection(drawingPage) }.value
            record("selection \(size) \(metrics)")
        }
    }
}

/// Time the same region on the final drawing with and without the grid.
/// Check every selected ID before accepting a timing. Index setup is separate.
private func probeSelection(_ page: Page) throws -> String {
    var index = InkGrid()
    let start = elapsed()
    index.update(page.drawing)
    let build = elapsed() - start
    var scan = [Double](), indexed = [Double]()
    for i in 0..<12 {
        let rect = CGRect(x: 35 + 43 * i, y: 45 + 32 * i, width: 80, height: 48)
        let path = CGPath(ellipseIn: rect, transform: nil)
        let t = elapsed()
        let expected = page.enclosed(by: path)
        let mid = elapsed()
        let actual = index.enclosed(by: path)
        let end = elapsed()
        guard actual == expected, !expected.isEmpty else { throw BenchError.invalidRun }
        scan.append(mid - t)
        indexed.append(end - mid)
    }
    var next = page.drawing
    next.strokes.append(stroke(77))
    let delta = InkEdit(before: page.drawing, after: next)
    guard delta.retainedStrokeCount == 1 else { throw BenchError.invalidRun }
    return ([build] + scan + indexed).map { String($0) }.joined(separator: " ")
}

private extension Trial {
    func recovery() async throws {
        for size in [1000, 10000, 50000] {
            status = "Recovering \(size) strokes"
            let url = folder.appending(path: "recover-\(size).sqlite")
            let room = UUID()
            let result = try await Task.detached {
                let seed = try PageStore(url: url, room: room)
                var page = await seed.load()
                for start in stride(from: 0, to: size, by: 3000) {
                    page.drawing.strokes.append(contentsOf: (start..<min(start + 3000, size)).map(stroke))
                    page.revision = try await seed.commit(page)
                    guard let packet = try await seed.pending().first else { throw BenchError.invalidRun }
                    try await seed.receive(packet, sequence: page.revision)
                }
                // Add a compressible history of ordinary edits at each size.
                for i in 0..<100 {
                    page.text = "Edit \(i)"
                    page.revision = try await seed.commit(page)
                    guard let packet = try await seed.pending().first else { throw BenchError.invalidRun }
                    try await seed.receive(packet, sequence: page.revision)
                }
                return page.drawing.strokes.map(\.id)
            }.value
            let report = try await Task.detached {
                func measure() async throws -> (Double, PageStore) {
                    let t = elapsed()
                    let store = try PageStore(url: url, room: room)
                    let page = await store.load()
                    let duration = elapsed() - t
                    guard page.text == "Edit 99", page.drawing.strokes.map(\.id) == result,
                          try await store.pending().isEmpty else { throw BenchError.invalidRun }
                    return (duration, store)
                }
                func bytes(_ sql: String) throws -> Int64 {
                    var db: OpaquePointer?
                    var query: OpaquePointer?
                    defer { sqlite3_finalize(query); sqlite3_close(db) }
                    guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
                          sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK,
                          sqlite3_step(query) == SQLITE_ROW else { throw BenchError.invalidRun }
                    return sqlite3_column_int64(query, 0)
                }
                let journal = "SELECT sum(length(payload)) + coalesce((SELECT sum(length(packed)) FROM history_blocks),0) FROM commits"
                let (before, store) = try await measure()
                let raw = try bytes(journal)
                let start = elapsed()
                try await store.checkpoint(force: true)
                let write = elapsed() - start
                let compressed = try bytes(journal)
                let cache = try bytes("SELECT length(document) + length(ink) + length(preview) FROM recovery")
                let read = elapsed()
                guard let png = try PageStore.preview(at: url, room: room),
                      let src = CGImageSourceCreateWithData(png as CFData, nil),
                      CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil
                else { throw BenchError.invalidRun }
                let preview = elapsed() - read
                let (after, reopened) = try await measure()
                guard reopened.recoveredRevision != nil else { throw BenchError.invalidRun }
                return "recovery \(size) \(before) \(after) \(write) \(preview) \(raw) \(compressed) \(cache) \(peak())"
            }.value
            record(report)
        }
    }
}
#endif
