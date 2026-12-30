import DoodleKit
import PencilKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct DoodleApp: App {
    @ViewBuilder private var root: some View {
        #if PHASE0_BENCH
        if ProcessInfo.processInfo.environment["P0_RUN"] != nil { BenchmarkView() }
        else { Notebook() }
        #elseif DEBUG
        if let value = ProcessInfo.processInfo.environment["DOODLE_CHECK_UPGRADE"],
           let run = UUID(uuidString: value) {
            MigrationCheck(run: run)
        } else { Notebook() }
        #else
        Notebook()
        #endif
    }

    var body: some Scene {
        #if os(macOS)
        Window("Doodle", id: "page") {
            root.frame(minWidth: 650, minHeight: 500)
        }
        .defaultSize(width: 960, height: 860)
        .windowStyle(.hiddenTitleBar)
        #else
        WindowGroup { root }
        #endif
    }
}

enum Tool: String, CaseIterable {
    case pen = "Pen", highlighter = "Highlighter", text = "Text", lasso = "Lasso", erase = "Stroke Eraser", pdf = "Select PDF"
    var icon: String {
        switch self {
        case .pen: "pencil.tip"
        case .highlighter: "highlighter"
        case .text: "textformat"
        case .lasso: "lasso"
        case .erase: "eraser"
        case .pdf: "rectangle.dashed"
        }
    }
}

@MainActor @Observable
final class Editor {
    private(set) var page = Page()
    #if PHASE0_BENCH
    func showFixture(_ next: Page) { page = next }
    #endif
    private(set) var ready = false
    private(set) var openingInk: CGImage?
    private var openingVersion: UUID?
    var initialInk: CGImage? { page.inkVersion == openingVersion ? openingInk : nil }

    func finishPreview() {
        openingInk = nil
        openingVersion = nil
    }

    func checkpointIfIdle() async {
        guard ready, !saving, !dirty, !strokeActive, let store else { return }
        do {
            try await Task.sleep(for: .seconds(6))
            guard ready, !saving, !dirty, !strokeActive, self.store === store else { return }
            try await store.checkpoint()
            if self.store === store { try await catalogStore?.checkpoint() }
        } catch {
            // The journal already contains every edit. Retry on a later idle interval.
        }
    }

    private(set) var saving = false
    private(set) var failure: String?
    #if os(iOS)
    let brushes = BrushPreferences()
    #endif
    var tool = Tool.pen {
        didSet {
            pdfRegion = nil
            if tool != .lasso {
                cachedGrid = InkGrid()
                gridVersion = nil
            }
        }
    }
    var selected = Set<UUID>()
    var pdfRegion: PDFRegion?
    var zoom = 1.0
    #if os(macOS)
    var visiblePaperRect = CGRect.zero
    var pdfViewport: CGRect {
        CGRect(x: (visiblePaperRect.minX - 26) / zoom,
               y: (visiblePaperRect.minY - 26) / zoom - Page.textHeight,
               width: visiblePaperRect.width / zoom, height: visiblePaperRect.height / zoom)
    }
    #else
    var pdfViewport = CGRect.zero
    #endif
    var showIDs = false
    @ObservationIgnored private var cachedGrid = InkGrid()
    @ObservationIgnored private var gridVersion: UUID?
    func reuseSelectionGrid(_ index: InkGrid, version: UUID) {
        guard version == page.inkVersion, tool == .lasso else { return }
        cachedGrid = index
        gridVersion = version
    }

    var inkGrid: InkGrid {
        if gridVersion != page.inkVersion {
            cachedGrid.update(page.drawing)
            gridVersion = page.inkVersion
        }
        return cachedGrid
    }

    @ObservationIgnored private var countVersion: UUID?
    @ObservationIgnored private var cachedCount = 0
    var strokeCount: Int {
        if countVersion != page.inkVersion {
            cachedCount = page.drawing.strokes.count
            countVersion = page.inkVersion
        }
        return cachedCount
    }
    var strokeCountLabel: String {
        if !selected.isEmpty { return "\(selected.count) selected" }
        let count = strokeCount
        return count == 1 ? "1 stroke" : "\(count) strokes"
    }

    var selectionDetail: String {
        guard !selected.isEmpty else { return "" }
        let strokes = inkGrid.selection(selected)
        return selected.map(\.uuidString).sorted().joined(separator: ",") + " @ " + String(Int(strokes.bounds.midX))
    }

    private var store: PageStore?
    private var base = Page()
    private var dirty = false
    private var pendingRemote: Page?
    private enum Action {
        case ink(InkHistoryEntry)
        case annotation(AnnotationEdit)
        case block(before: TextBlock?, after: TextBlock, group: UUID)

        @MainActor var ready: Bool {
            if case let .ink(entry) = self { return entry.edit != nil }
            return true
        }
    }
    private var past = [Action]()
    private var future = [Action]()
    var canUndo: Bool { past.last?.ready == true && !saving }
    var canRedo: Bool { future.last?.ready == true && !saving }
    var openAnnotation: Annotation?
    private(set) var applying = false
    var blockedUndo = false
    var showSync = false
    var pairing: Pairing?
    var shared = false
    var paused = false
    private(set) var library = Library()
    private(set) var currentID = Library.firstPage
    private(set) var switching = false
    private(set) var changingLibrary = false
    private(set) var location = LibraryLocation(root: Invitation.directory, pairing: nil)
    private(set) var offline = OfflineIndex()
    var pdfFolder: URL { location.assets }
    var background: PDFBackground? { library.items[currentID]?.background }
    var available: Bool {
        guard shared, let item = library.items[currentID] else { return true }
        return offline.available(item)
    }
    @ObservationIgnored private var preparation: Task<Void, Never>?
    private var preparationID = UUID()
    private var refreshOnReconnect = false
    private var catalogStore: PageStore?
    private(set) var catalogRevision = 0
    // A peer may trash this notebook while the Pencil is down. Keep the canvas
    // mounted for its final samples and any local save or retry.
    var pageVisible: Bool { strokeActive || saving || dirty || library.visible(currentID) }
    var currentBook: UUID { library.items[currentID]?.book ?? Library.firstBook }
    var pages: [Library.Item] { library.pages(in: currentBook) }
    var currentIndex: Int? { pages.firstIndex { $0.id == currentID } }
    var canNavigate: Bool { ready && !switching && !saving && !dirty && !strokeActive && !applying && !changingLibrary }

    private enum Stream: Hashable { case page, catalog, otherPages }
    private var states: [Stream: String] = [:]
    var syncStatus: String {
        if !shared { return "Local only" }
        if paused { return "Paused" }
        for value in ["History mismatch", "Check connection", "Offline · retrying", "Connecting…", "Syncing…"] {
            if states.values.contains(value) { return value }
        }
        return "Synced"
    }
    @ObservationIgnored private var connection: Task<Void, Never>?
    private var connectionID = UUID()
    private(set) var strokeActive = false
    private var gestureEnd: Task<Void, Never>?

    func open() async {
        guard !ready, !switching else { return }
        #if os(macOS)
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            await openLibrary(LibraryLocation(root: URL.temporaryDirectory.appending(path: UUID().uuidString), pairing: nil))
            return
        }
        #endif
        #if DEBUG
        if let key = ProcessInfo.processInfo.environment["DOODLE_TEST_PAGE"], let id = UUID(uuidString: key) {
            await openLibrary(LibraryLocation(root: Invitation.directory.appending(path: "Tests/\(id)"), pairing: nil))
            return
        }
        #endif
        pairing = Invitation.load()
        let preferShared = UserDefaults.standard.object(forKey: "openSharedPage") as? Bool ?? true
        await openLibrary(LibraryLocation(root: Invitation.directory, pairing: preferShared ? pairing : nil))
    }

    func switchPage(to pair: Pairing?) async {
        guard canNavigate else { return }
        await openLibrary(LibraryLocation(root: location.root, pairing: pair))
        if ready && location.root == Invitation.directory { UserDefaults.standard.set(shared, forKey: "openSharedPage") }
    }

    /// Check the proposed route before replacing the only saved invitation.
    /// Keep the open store, undo stack and offline preference on an address change.
    func connectRelay(_ code: String, replacingLibrary: Bool = false) async throws {
        let candidate = try Pairing(code)
        if let pairing, pairing.room != candidate.room, !replacingLibrary {
            throw SyncError.invalidPairing
        }
        let next = LibraryLocation(root: location.root, pairing: candidate)
        let sameLibrary = pairing?.room == candidate.room
        let id = shared && sameLibrary ? currentID : (UserDefaults.standard.string(forKey: next.resumeKey)
            .flatMap(UUID.init(uuidString:)) ?? Library.firstPage)
        guard let catalog = next.catalogPair, let channel = next.channel(id) else { throw SyncError.invalidPairing }
        try await catalog.verify(historyAt: next.catalog)
        try await channel.verify(historyAt: next.url(id))
        try Task.checkCancellation()
        guard canNavigate else { throw PageError.staleEdit }
        pairing = try Invitation.save(code, directory: next.root)
        if sameLibrary {
            if shared {
                location = next
                startSync()
            }
        } else {
            await switchPage(to: candidate)
        }
    }

    func navigate(to id: UUID) async {
        guard canNavigate, library.visible(id), id != currentID else { return }
        await openLibrary(location, selecting: id)
    }

    func editLibrary(_ edit: Library.Edit) async throws {
        guard canNavigate, let catalogStore else { throw PageError.staleEdit }
        changingLibrary = true
        defer { changingLibrary = false }
        let result = try await catalogStore.editLibrary(edit)
        if shared {
            switch edit {
            case let .newBook(_, page, _), let .newPage(page, _, _):
                offline.pages.insert(page)
            case let .importPDF(_, _, source, pages):
                offline.pages.formUnion(pages)
                offline.files.insert(source.digest)
            default: break
            }
            offline.save(location)
        }
        acceptCatalog(result)
    }

    func importPDF(_ url: URL) async throws -> UUID {
        guard canNavigate else { throw PageError.staleEdit }
        let folder = pdfFolder
        let source = try await Task.detached { try PDFSource.store(url, in: folder) }.value
        guard folder == pdfFolder, canNavigate else { throw PageError.staleEdit }
        let raw = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = raw.isEmpty ? "Imported PDF" : String(raw.prefix(100))
        let ids = (0..<source.pageCount).map { _ in UUID() }
        try await editLibrary(.importPDF(book: UUID(), name: name, source: source, pages: ids))
        return ids[0]
    }

    func download(_ book: UUID, enabled: Bool) {
        guard shared else { return }
        if enabled { offline.books.insert(book) } else { offline.books.remove(book) }
        offline.checked.subtract(library.pages(in: book).map(\.id))
        offline.save(location)
        prepareOffline()
    }

    private func acceptCatalog(_ value: Page) {
        guard value.revision > catalogRevision else { return }
        catalogRevision = value.revision
        library = value.library
        prepareOffline()
    }

    func openLibrary(_ next: LibraryLocation, selecting requestedID: UUID? = nil) async {
        guard !switching, !dirty, !saving, !strokeActive else { return }
        switching = true
        defer { switching = false }
        stopSync()
        let readyBeforeOpen = ready
        gestureEnd?.cancel()
        ready = false
        finishPreview()
        await connection?.value
        await preparation?.value
        failure = nil
        do {
            let catalog = try await Task.detached {
                try PageStore(url: next.catalog, room: next.catalogPair?.room)
            }.value
            let metadata = await catalog.load()
            let last = UserDefaults.standard.string(forKey: next.resumeKey).flatMap(UUID.init(uuidString:))
            let requested = requestedID ?? last ?? Library.firstPage
            let id = metadata.library.visible(requested) ? requested : metadata.library.firstVisible ?? Library.firstPage
            openingInk = await Task.detached { () -> CGImage? in
                guard metadata.library.visible(id),
                      let bytes = try? PageStore.preview(at: next.url(id), room: next.channel(id)?.room),
                      let src = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
                return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            }.value
            let db = try await Task.detached { try next.open(id) }.value
            base = await db.load()
            if !readyBeforeOpen || location.folder != next.folder {
                offline = await Task.detached { OfflineIndex.load(next) }.value
            }
            if base.revision > 0 && base.pendingAssets.isEmpty { offline.pages.insert(id) }
            location = next
            currentID = id
            catalogStore = catalog
            catalogRevision = metadata.revision
            library = metadata.library
            UserDefaults.standard.set(id.uuidString, forKey: next.resumeKey)
            page = base
            openingVersion = page.inkVersion
            #if os(iOS)
            if strokeCount < 2048 { finishPreview() }
            #endif
            store = db
            pendingRemote = nil
            selected.removeAll()
            openAnnotation = nil
            cachedGrid = InkGrid()
            gridVersion = nil
            past.removeAll()
            future.removeAll()
            tool = .pen
            zoom = 1
            #if os(iOS)
            pdfViewport = .zero
            #endif
            strokeActive = false
            shared = next.pairing != nil
            if let pair = next.pairing { pairing = pair }
            paused = shared && UserDefaults.standard.bool(forKey: next.pauseKey)
            ready = true
            startSync(refresh: false)
        } catch { finishPreview(); failure = error.localizedDescription }
    }

    func togglePause() {
        paused.toggle()
        UserDefaults.standard.set(paused, forKey: location.pauseKey)
        startSync()
    }

    deinit { connection?.cancel(); preparation?.cancel() }

    func stopSync() {
        connectionID = UUID()
        connection?.cancel()
        preparationID = UUID()
        preparation?.cancel()
    }

    func startSync(refresh: Bool = true) {
        stopSync()
        guard shared, !paused, let store, let catalogStore,
              let channel = location.channel(currentID), let metadata = location.catalogPair else { return }
        let id = connectionID
        states = [.page: "Connecting…", .catalog: "Connecting…", .otherPages: "Syncing…"]
        if refresh { offline.checked.removeAll() }
        prepareOffline()
        let content = SyncSession(store: store, pairing: channel) { [weak self] event in
            await self?.handle(event, stream: .page, id: id)
        }
        let catalog = SyncSession(store: catalogStore, pairing: metadata) { [weak self] event in
            await self?.handle(event, stream: .catalog, id: id)
        }
        let previous = connection
        connection = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await content.run() }
                group.addTask { await catalog.run() }
            }
        }
    }

    private func prepareOffline() {
        guard ready, shared, !paused else { return }
        let previous = preparation
        previous?.cancel()
        let token = UUID()
        preparationID = token
        states[.otherPages] = "Syncing…"
        preparation = Task { [weak self, library, location, currentID] in
            await previous?.value
            var delay = 1
            while !Task.isCancelled, let cache = self?.offline, self?.preparationID == token {
                do {
                    let done = try await location.prepare(library, current: currentID, cache: cache) { [weak self] event in
                        await self?.progress(event, token: token)
                    }
                    guard self?.preparationID == token else { return }
                    self?.states[.otherPages] = done ? "Synced" : "Syncing…"
                    if done { return }
                } catch {
                    guard !Task.isCancelled, self?.preparationID == token else { return }
                    if case SyncError.historyMismatch = error {
                        self?.states[.otherPages] = "History mismatch"
                        return
                    }
                    self?.states[.otherPages] = error is URLError ? "Offline · retrying" : "Check connection"
                }
                try? await Task.sleep(for: .seconds(delay))
                delay = min(8, delay * 2)
            }
        }
    }

    private func progress(_ event: LibraryLocation.Progress, token: UUID) {
        guard token == preparationID else { return }
        switch event {
        case .page(let id):
            offline.pages.insert(id)
            offline.checked.insert(id)
        case .source(let source):
            offline.files.insert(source.digest)
            offline.confirmed.insert(source.digest)
        }
        offline.save(location)
    }

    private func handle(_ event: SyncEvent, stream: Stream, id: UUID) {
        guard id == connectionID else { return }
        switch event {
        case .connecting: states[stream] = "Connecting…"
        case .offline:
            states[stream] = "Offline · retrying"
            if stream == .catalog { refreshOnReconnect = true }
        case .sending: states[stream] = "Syncing…"
        case .synced:
            states[stream] = "Synced"
            if stream == .catalog && refreshOnReconnect {
                refreshOnReconnect = false
                offline.checked.removeAll()
                prepareOffline()
            }
            if stream == .page && page.pendingAssets.isEmpty {
                offline.checked.insert(currentID)
                if offline.pages.insert(currentID).inserted { offline.save(location) }
            }
        case .historyMismatch: states[stream] = "History mismatch"
        case .rejected: states[stream] = "Check connection"
        case .received(let update):
            if stream == .catalog { acceptCatalog(update); return }
            if stream == .page && update.id == page.id && update.revision > base.revision {
                pendingRemote = update
                applyRemoteIfIdle()
            }
        }
    }

    func beginStroke() {
        gestureEnd?.cancel()
        strokeActive = true
    }

    func endStroke() {
        gestureEnd?.cancel()
        gestureEnd = Task {
            // PencilKit can deliver final pressure samples after tool lift.
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            strokeActive = false
            applyRemoteIfIdle()
        }
    }

    private func applyRemoteIfIdle() {
        guard !dirty, !saving, !strokeActive, let next = pendingRemote else { return }
        pendingRemote = nil
        guard next.revision >= base.revision else { return }
        base = next
        page = next
        if !selected.isEmpty { selected.formIntersection(page.drawing.strokes.map(\.id)) }
    }

    func setText(_ text: String) {
        guard ready, !switching, available, page.text != text else { return }
        page.text = text
        save()
    }

    func editBlock(_ value: TextBlock, on pageID: UUID, group: UUID = UUID()) {
        guard page.id == pageID, ready, !switching, !applying, available, pageVisible else { return }
        let before = page.textBlocks[value.id]
        guard before != value else { return }
        // Consecutive typing in one focus session is one toolbar undo. Never
        // group across a peer's edit, a geometry change or another action.
        if case let .block(first, last, token) = past.last, token == group, last == before {
            past.removeLast()
            if first != value { record(.block(before: first, after: value, group: group)) }
            else { future.removeAll() }
        } else {
            record(.block(before: before, after: value, group: group))
        }
        page.setBlock(value)
        save()
    }

    func changeInk(_ next: PKDrawing) {
        guard ready, !switching, available, next != page.drawing else { return }
        record(.ink(InkHistoryEntry(before: page.drawing, after: next)))
        replaceInk(next)
    }

    private func record(_ action: Action) {
        past.append(action)
        if past.count > 60 { past.removeFirst() }
        future.removeAll()
    }

    func apply(_ edit: AnnotationEdit) async throws {
        if case let .insertPDF(note, region, _) = edit {
            guard available, pageVisible, !switching, note.pageID == page.id, region.matches(background)
            else { throw PageError.staleEdit }
        }
        try await write(edit, undo: false)
        record(.annotation(edit))
    }

    private func write(_ edit: AnnotationEdit, undo: Bool) async throws {
        guard let store, !saving, !dirty, !strokeActive else { throw PageError.staleEdit }
        applying = true
        saving = true
        defer {
            saving = false
            applying = false
            applyRemoteIfIdle()
            if dirty { save() }
        }
        let result = try await store.apply(edit, undo: undo)
        if result.revision >= (pendingRemote?.revision ?? 0) { pendingRemote = result }
    }

    func replay(undo: Bool) async {
        guard !saving, let action = undo ? past.last : future.last else { return }
        switch action {
        case .ink(let entry):
            guard let edit = entry.edit else { return }
            guard let result = edit.applied(to: page.drawing, undo: undo) else { blockedUndo = true; return }
            replaceInk(result)
        case let .block(before, after, _):
            var hidden = after
            hidden.deleted = true
            let prior = before ?? hidden
            guard page.textBlocks[after.id] == (undo ? after : prior) else { blockedUndo = true; return }
            page.setBlock(undo ? prior : after)
            save()
        case .annotation(let edit):
            do { try await write(edit, undo: undo) }
            catch { blockedUndo = true; return }
        }
        if undo {
            future.append(past.removeLast())
        } else {
            past.append(future.removeLast())
        }
    }

    private func replaceInk(_ next: PKDrawing) {
        page.drawing = next
        if !selected.isEmpty { selected.formIntersection(next.strokes.map(\.id)) }
        save()
    }

    func save() {
        dirty = true
        guard !saving, let store else { return }
        failure = nil
        saving = true
        Task {
            defer {
                saving = false
                applyRemoteIfIdle()
            }
            do {
                while dirty {
                    dirty = false
                    let snapshot = page
                    let result = try await store.commitDraft(snapshot, from: base)
                    base = result.draft
                    page.revision = base.revision
                    if result.merged.revision >= (pendingRemote?.revision ?? 0) {
                        pendingRemote = result.merged
                    }
                }
            } catch {
                dirty = true
                failure = error.localizedDescription
            }
        }
    }
}

struct InkFile: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    var data: Data
    init(_ drawing: PKDrawing) { data = drawing.dataRepresentation() }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private let accent = Color(red: 0.04, green: 0.43, blue: 0.36)
private let workspace = Color(red: 0.933, green: 0.946, blue: 0.94)

struct Notebook: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var editor = Editor()
    @State private var aiSettings = false
    @State private var showLibrary = false
    @State private var showPages = false
    @State private var showExport = false
    @State private var snapshot: InkSnapshot?
    @State private var preparing = false
    @State private var exporting = false
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            if editor.ready && !editor.pageVisible {
                ContentUnavailableView {
                    Label("No page selected", systemImage: "books.vertical")
                } actions: {
                    Button("Open Library") { showLibrary = true }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("library")
                    Button("Page Sync") { editor.showSync = true }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if editor.ready {
                header
                Divider()
                if !editor.available {
                    ContentUnavailableView {
                        Label(editor.paused || editor.syncStatus.contains("Offline") ? "Page unavailable offline" : "Downloading page…",
                              systemImage: "icloud.and.arrow.down")
                    } actions: {
                        Button(editor.paused ? "Resume Sync" : "Retry") {
                            if editor.paused { editor.togglePause() } else { editor.startSync() }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    #if os(iOS)
                    PadViewport(editor: editor).id(editor.page.id)
                    #else
                    ScrollView([.vertical, .horizontal]) {
                        Sheet(editor: editor)
                            .scaleEffect(editor.zoom, anchor: .topLeading)
                            .frame(width: Page.size.width * editor.zoom, height: Page.size.height * editor.zoom)
                            .padding(26)
                            .frame(minWidth: 0, maxWidth: .infinity)
                    }
                    .onScrollGeometryChange(for: CGRect.self) { geometry in
                        geometry.visibleRect
                    } action: { _, rect in
                        guard editor.background != nil else { return }
                        editor.visiblePaperRect = rect
                    }
                    .defaultScrollAnchor(.top, for: .alignment)
                    .id(editor.page.id)
                    #endif
                }
                Divider()
                footer
            } else if let failure = editor.failure {
                ContentUnavailableView {
                    Label("Couldn’t Open Note", systemImage: "exclamationmark.triangle")
                } description: { Text(failure) } actions: {
                    Button("Try Again") { Task { await editor.open() } }
                }
            } else if let preview = editor.openingInk {
                VStack {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                        .background(.white)
                    ProgressView("Opening note…")
                }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .disabled(editor.applying)
        .background(workspace)
        .preferredColorScheme(.light)
        .tint(accent)
        .task { await editor.open() }
        .task(id: editor.ready && !editor.saving && !editor.strokeActive ? [editor.page.revision, editor.catalogRevision] : nil) {
            await editor.checkpointIfIdle()
        }
        .onChange(of: editor.page.inkVersion) { _, _ in
            if editor.initialInk == nil { editor.finishPreview() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && editor.ready && editor.shared { editor.startSync() }
        }
        .sheet(item: $editor.openAnnotation) { note in AnnotationDetail(editor: editor, note: note) }
        .sheet(isPresented: $showLibrary) { LibraryBrowser(editor: editor) }
        .sheet(isPresented: $showPages) { PageGallery(editor: editor) }
        .sheet(isPresented: $showExport) { PDFExportPanel(editor: editor) }
        .sheet(isPresented: $aiSettings) { AISettings() }
        .sheet(item: $snapshot) { AskAI(snapshot: $0, editor: editor) }
        .sheet(isPresented: $editor.showSync) { SyncPanel(editor: editor) }
        .alert("Can’t Apply This Change", isPresented: $editor.blockedUndo) {
            Button("OK") {}
        } message: { Text("Check that the item is unchanged and the page has been saved.") }
        .fileExporter(isPresented: $exporting, document: exporting ? InkFile(editor.page.drawing) : nil,
                      contentType: .data, defaultFilename: "Doodle.drawing") { result in
            if case let .failure(e) = result { error = e.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let drawing = try PKDrawing(data: Data(contentsOf: url))
                editor.changeInk(editor.page.drawing.appending(drawing))
            } catch let e { error = e.localizedDescription }
        }
        .alert("Couldn’t Process Selection", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func ask() {
        guard let region = editor.pdfRegion, let pdf = editor.background else {
            do { snapshot = try InkSnapshot(page: editor.page, selected: editor.selected) }
            catch { self.error = error.localizedDescription }
            return
        }
        let page = editor.page
        let folder = editor.pdfFolder
        preparing = true
        Task {
            defer { preparing = false }
            do {
                let image = try await Task.detached(priority: .userInitiated) {
                    try InkSnapshot(page: page, background: pdf, folder: folder, region: region)
                }.value
                guard editor.pdfRegion == region, editor.pageVisible, editor.available,
                      image.canAttach(to: editor.page, background: editor.background) else { return }
                snapshot = image
            } catch { self.error = "Couldn’t prepare the PDF selection. Try again." }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { showLibrary = true } label: {
                HStack(spacing: 9) {
                    Image(systemName: "books.vertical.fill").font(.title2).foregroundStyle(accent)
                    ViewThatFits {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(editor.library.items[editor.currentBook]?.name ?? "Notebooks")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(editor.library.items[editor.currentID]?.name ?? "Page")
                                .font(.system(size: 17, weight: .semibold, design: .rounded))
                                .accessibilityIdentifier("pageTitle")
                        }.lineLimit(1).frame(minWidth: 75, maxWidth: 175, alignment: .leading)
                        EmptyView()
                    }
                }.contentShape(Rectangle())
            }
            .accessibilityLabel("Open Library").accessibilityIdentifier("library")
            .accessibilityValue(editor.library.items[editor.currentID]?.name ?? "")
            .keyboardShortcut("l", modifiers: [.command, .shift]).help("Open Library")
            .disabled(!editor.canNavigate)
            Spacer()
            #if os(iOS)
            InkToolbar(editor: editor, accent: accent)
                .disabled(editor.strokeActive || !editor.available)
            #else
            Button("Text", systemImage: "textformat") {
                editor.selected.removeAll()
                editor.tool = editor.tool == .text ? .pen : .text
            }
            .font(.title3).foregroundStyle(editor.tool == .text ? accent : Color.primary)
            .accessibilityIdentifier("textformat").help("Add or edit text boxes")
            .keyboardShortcut("t", modifiers: [.command, .shift])
            Button("Lasso", systemImage: "lasso") {
                editor.selected.removeAll()
                editor.tool = editor.tool == .lasso ? .pen : .lasso
            }
            .font(.title3).foregroundStyle(editor.tool == .lasso ? accent : Color.primary)
            .keyboardShortcut("l", modifiers: [.command, .option])
            .accessibilityIdentifier("lasso").help("Drag around ink or click a stroke")
            if editor.background != nil {
                Button("Select PDF", systemImage: "rectangle.dashed") {
                    editor.selected.removeAll()
                    editor.tool = editor.tool == .pdf ? .pen : .pdf
                }.font(.title3).foregroundStyle(editor.tool == .pdf ? accent : Color.primary)
                    .accessibilityIdentifier("rectangle.dashed").help("Select a PDF region for Ask AI")
            }
            #endif
            Divider().frame(height: 22)
            Button("Undo", systemImage: "arrow.uturn.backward") { Task { await editor.replay(undo: true) } }
                .disabled(!editor.canUndo).accessibilityIdentifier("undoInk")
            Button("Redo", systemImage: "arrow.uturn.forward") { Task { await editor.replay(undo: false) } }
                .disabled(!editor.canRedo).accessibilityIdentifier("redoInk")
            Spacer()
            if preparing {
                ProgressView().controlSize(.small)
            } else if editor.tool == .pdf && editor.pdfRegion == nil {
                Text("Drag to select").font(.callout.weight(.medium)).foregroundStyle(accent)
                    .accessibilityHint("Drag a box around the printed question to enable Ask AI.")
            } else if !editor.selected.isEmpty || editor.pdfRegion != nil {
                Button(action: ask) {
                    Label("Ask AI", systemImage: "sparkles").labelStyle(.titleAndIcon)
                        .font(.callout.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 36).background(accent, in: Capsule())
                }
                .accessibilityIdentifier("askAI")
            }
            Menu {
                Button("Settings…", systemImage: "gearshape") { aiSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
                Button("Page Sync", systemImage: "arrow.triangle.2.circlepath") { editor.showSync = true }
                if !editor.page.annotations.isEmpty {
                    Menu("AI Notes", systemImage: "sparkles") {
                        ForEach(editor.page.orderedAnnotations) { note in
                            Button(String(note.content.prefix(42))) { editor.openAnnotation = note }
                        }
                    }
                }
                let removed = editor.page.textBlocks.values.filter(\.deleted).sorted { $0.id.uuidString < $1.id.uuidString }
                if !removed.isEmpty {
                    Menu("Restore Text Box", systemImage: "arrow.uturn.backward") {
                        ForEach(removed) { block in
                            Button(block.text.isEmpty ? "Empty text box" : String(block.text.prefix(42))) {
                                guard var current = editor.page.textBlocks[block.id], current.deleted else { return }
                                current.deleted = false
                                editor.editBlock(current, on: editor.page.id)
                            }
                        }
                    }
                }
                Button("Browse Pages…", systemImage: "square.grid.2x2") { showPages = true }
                    .keyboardShortcut("g", modifiers: [.command])
                    .disabled(!editor.canNavigate)
                Button("Export PDF…", systemImage: "doc.richtext") { showExport = true }
                    .disabled(!editor.canNavigate || !editor.available)
                Divider()
                Button("Insert Sample Drawing", systemImage: "function") {
                    editor.changeInk(editor.page.drawing.appending(SampleInk.parabola()))
                }
                Button("Import Ink", systemImage: "square.and.arrow.down") { importing = true }
                Button("Export Ink", systemImage: "square.and.arrow.up") { exporting = true }
                    .disabled(editor.strokeCount == 0)
                Button("Show Stroke IDs", systemImage: "list.number") { editor.showIDs = true }
            } label: { Image(systemName: "ellipsis.circle").font(.title2) }
            .accessibilityLabel("Page Options")
            .accessibilityIdentifier("options")
            .fixedSize()
        }
        .buttonStyle(.plain).labelStyle(.iconOnly)
        .padding(.horizontal, 20).frame(height: 60).background(.white)
        .sheet(isPresented: $editor.showIDs) {
            VStack(spacing: 14) {
                Text("Stroke IDs · Revision \(editor.page.revision)").font(.headline)
                List(editor.page.drawing.strokes) { stroke in
                    HStack {
                        Image(systemName: editor.selected.contains(stroke.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(accent)
                        Text(stroke.id.uuidString).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                Button("Done") { editor.showIDs = false }
            }.padding().frame(minWidth: 380, minHeight: 360)
        }
    }

    private func go(_ delta: Int) {
        guard let index = editor.currentIndex, editor.pages.indices.contains(index + delta) else { return }
        let id = editor.pages[index + delta].id
        Task { await editor.navigate(to: id) }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let message = editor.failure {
                Text(message).foregroundStyle(.red).lineLimit(2)
                Button("Try Again", action: editor.save)
            } else {
                Label(editor.saving ? "Saving…" : "Saved locally",
                      systemImage: editor.saving ? "clock" : "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon).foregroundStyle(accent).accessibilityIdentifier("saveState")
            }
            Spacer()
            Button(editor.shared ? editor.syncStatus : "Sync", systemImage: "arrow.triangle.2.circlepath") {
                editor.showSync = true
            }
            .labelStyle(.titleAndIcon).foregroundStyle(accent).accessibilityIdentifier("sync")
            if !editor.page.pendingAssets.isEmpty { Text("Waiting for attachment…") }
            if !editor.page.hiddenConflicts.isEmpty { Text("Conflicting strokes hidden") }
            Spacer()
            if let index = editor.currentIndex, editor.pages.count > 1 {
                Button("Previous Page", systemImage: "chevron.left") { go(-1) }
                    .disabled(index == 0 || !editor.canNavigate).accessibilityIdentifier("previousPage")
                Button { showPages = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.grid.2x2")
                        Text("\(index + 1) / \(editor.pages.count)").monospacedDigit()
                    }.padding(.horizontal, 10).padding(.vertical, 5)
                        .background(accent.opacity(0.09), in: Capsule()).foregroundStyle(accent)
                }.disabled(!editor.canNavigate).accessibilityLabel("Browse Pages")
                    .accessibilityValue("Page \(index + 1) of \(editor.pages.count)")
                    .accessibilityIdentifier("pagePosition")
                Button("Next Page", systemImage: "chevron.right") { go(1) }
                    .disabled(index + 1 >= editor.pages.count || !editor.canNavigate).accessibilityIdentifier("nextPage")
                Spacer()
            }
            Text(editor.strokeCountLabel)
                .accessibilityIdentifier("inkCount")
                .accessibilityValue(editor.selectionDetail)
            Divider().frame(height: 14)
            Button("Zoom Out", systemImage: "minus") { editor.zoom = max(0.4, editor.zoom / 1.2) }
                .labelStyle(.iconOnly)
            Button("\(Int((editor.zoom * 100).rounded()))%") { editor.zoom = 1 }
                .frame(width: 44)
            Button("Zoom In", systemImage: "plus") { editor.zoom = min(3, editor.zoom * 1.2) }
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.plain).font(.callout.monospacedDigit()).labelStyle(.iconOnly)
        .padding(.horizontal, 20).frame(height: 42).background(.white)
    }
}

struct Sheet: View {
    let editor: Editor
    var body: some View {
        let pageID = editor.page.id
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: Binding(get: { editor.page.text }, set: { text in
                    if editor.page.id == pageID { editor.setText(text) }
                }))
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 21))
                    .accessibilityLabel("Note text")
                    #if PHASE0_BENCH
                    .onChange(of: editor.page.text) { _, _ in FrameProbe.shared.ready("text") }
                    #endif
                if editor.page.text.isEmpty {
                    Text("Type your notes here…").foregroundStyle(.tertiary)
                        .font(.system(size: 21)).padding(5).allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 34).padding(.vertical, 18).frame(height: Page.textHeight)
            ZStack(alignment: .topLeading) {
                if let pdf = editor.background {
                    PDFPaper(editor: editor, background: pdf)
                } else {
                    Canvas { context, size in
                        var dots = Path()
                        for x in stride(from: 24.0, to: size.width, by: 24) {
                            for y in stride(from: 24.0, to: size.height, by: 24) {
                                dots.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                            }
                        }
                        context.fill(dots, with: .color(.gray.opacity(0.26)))
                    }
                }
                #if os(iOS)
                if editor.tool == .lasso {
                    SelectionSurface(editor: editor)
                } else {
                    WritingSurface(editor: editor).allowsHitTesting(editor.tool != .pdf && editor.tool != .text)
                }
                #else
                TiledInk(page: editor.page, selectionEditor: editor.tool == .lasso ? editor : nil,
                         preview: editor.initialInk) { _ in editor.finishPreview() }
                if editor.tool == .lasso { MacLasso(editor: editor) }
                #endif
                TextBlockLayer(editor: editor)
                    .allowsHitTesting(editor.tool == .text)
                    .zIndex(editor.tool == .text ? 1 : 0)
                AnnotationLayer(editor: editor).allowsHitTesting(editor.tool != .pdf && editor.tool != .text)
                if editor.tool == .pdf, let pdf = editor.background {
                    PDFRegionPicker(editor: editor, background: pdf)
                }
            }
            .overlay(alignment: .top) { Divider() }.clipped()
        }
        .frame(width: Page.size.width, height: Page.size.height)
        .background(.white)
        .shadow(color: .black.opacity(0.09), radius: 8, y: 3)
    }
}

#if DEBUG
/// Development-only launch mode. Never starts sync or opens a live store for writing.
private struct MigrationCheck: View {
    let run: UUID
    @State private var status = "Checking notebook backups…"

    var body: some View {
        ProgressView(status).task {
            let directory = Invitation.directory
            let report = await Task.detached { () -> String in
                var output = ""
                do {
                    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                    for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                        let name = file.deletingPathExtension().lastPathComponent
                        let room = name.hasPrefix("shared-") ? UUID(uuidString: String(name.dropFirst(7))) : nil
                        guard file.pathExtension == "sqlite", name == "page" || room != nil else { continue }
                        output += try await PageStore.rehearseUpgrade(at: file, room: room) + "\n"
                    }
                    return output + "done\n"
                } catch {
                    return output + "failed \(type(of: error)) \((error as NSError).code)\n"
                }
            }.value
            #if os(macOS)
            try? FileHandle.standardOutput.write(contentsOf: Data(report.utf8))
            NSApplication.shared.terminate(nil)
            #else
            do {
                try Data(report.utf8).write(to: URL.documentsDirectory.appending(path: run.uuidString + ".txt"),
                                            options: .withoutOverwriting)
                status = report.hasSuffix("done\n") ? "Check complete" : "Check failed"
            } catch { status = "Check failed" }
            #endif
        }
    }
}
#endif
