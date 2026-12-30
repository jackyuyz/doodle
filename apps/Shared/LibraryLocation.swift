import DoodleKit
import Foundation

/// Catalog, pages and last-viewed state are scoped to one library. Only the
/// original page uses the old filename and the original relay channel.
struct LibraryLocation: Sendable {
    let root: URL
    let pairing: Pairing?
    var folder: URL { root.appending(path: "Libraries/" + (pairing?.room.uuidString ?? "Local")) }
    var catalog: URL { folder.appending(path: "catalog.sqlite") }
    var resumeKey: String { "lastPage." + root.lastPathComponent + "." + folder.lastPathComponent }
    var catalogPair: Pairing? { pairing?.channel(Library.catalogID) }

    func url(_ id: UUID) -> URL {
        guard id == Library.firstPage else { return folder.appending(path: "\(id).sqlite") }
        return root.appending(path: pairing.map { "shared-\($0.room.uuidString).sqlite" } ?? "page.sqlite")
    }

    func channel(_ id: UUID) -> Pairing? {
        id == Library.firstPage ? pairing : pairing?.channel(id)
    }

    func open(_ id: UUID) throws -> PageStore {
        try PageStore(url: url(id), room: channel(id)?.room, localID: id == Library.firstPage ? nil : id)
    }

    var assets: URL { folder.appending(path: "PDF") }
    var indexKey: String { resumeKey + ".offline.v1" }
    var pauseKey: String { root == Invitation.directory ? "syncPaused" : resumeKey + ".paused" }

    enum Progress: Sendable {
        case page(UUID), source(PDFSource)
    }

    /// One additional page at most. The editor cancels and joins this worker
    /// before a different page store becomes writable.
    func prepare(_ library: Library, current: UUID, cache: OfflineIndex,
                 update: @escaping @Sendable (Progress) async -> Void) async throws -> Bool {
        guard let pairing else { return true }
        var needed = Set<PDFSource>()
        var fetch = [UUID]()
        for page in library.items.values {
            try Task.checkCancellation()
            guard let parent = page.book else { continue }
            let pinned = cache.books.contains(parent) && library.visible(page.id)
            if let pdf = page.background?.source,
               (page.id == current || pinned || cache.requiresUpload(pdf)) {
                needed.insert(pdf)
            }
            guard page.id != current else { continue }
            if try PageStore.hasPending(at: url(page.id)) {
                try await catchUp(page.id)
                await update(.page(page.id))
            } else if pinned && !cache.checked.contains(page.id) {
                fetch.append(page.id)
            }
        }
        var complete = true
        for pdf in needed {
            try Task.checkCancellation()
            let upload = cache.requiresUpload(pdf)
            if !upload && cache.files.contains(pdf.digest) { continue }
            if try await pdf.transfer(in: assets, pairing: pairing, upload: upload) {
                await update(.source(pdf))
            } else { complete = false }
        }
        for id in fetch {
            try Task.checkCancellation()
            try await catchUp(id)
            await update(.page(id))
        }
        return complete
    }

    private func catchUp(_ id: UUID) async throws {
        guard let pair = channel(id) else { throw SyncError.notShared }
        if !FileManager.default.fileExists(atPath: url(id).path), try await !pair.hasHistory() { return }
        let store = try open(id)
        try await SyncSession(store: store, pairing: pair) { _ in }.catchUp()
        guard try await store.pending(limit: 1).isEmpty,
              await store.load().pendingAssets.isEmpty else { throw SyncError.invalidMessage }
    }
}

/// Device-local state. A catalog reference or an empty SQLite file alone cannot
/// prove that a remote page has finished replaying.
struct OfflineIndex: Codable, Sendable {
    var books = Set<UUID>()
    var pages = Set<UUID>()
    var confirmed = Set<String>()
    var files = Set<String>()
    var checked = Set<UUID>()
    private enum CodingKeys: CodingKey { case books, pages, confirmed }

    // Reconstruct pending uploads from the durable catalog and source files
    // even if the app stopped between a catalog commit and a defaults write.
    func requiresUpload(_ source: PDFSource) -> Bool {
        files.contains(source.digest) && !confirmed.contains(source.digest)
    }

    static func load(_ location: LibraryLocation) -> Self {
        var index = UserDefaults.standard.data(forKey: location.indexKey)
            .flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
        let paths = (try? FileManager.default.contentsOfDirectory(atPath: location.assets.path)) ?? []
        index.files = Set(paths.filter { $0.hasSuffix(".pdf") }.map { String($0.dropLast(4)) })
        return index
    }

    func save(_ location: LibraryLocation) {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: location.indexKey)
        }
    }

    func available(_ page: Library.Item) -> Bool {
        pages.contains(page.id) && (page.background.map { files.contains($0.source.digest) } ?? true)
    }
}

extension LibraryLocation {
    func snapshot(_ id: UUID) throws -> Page {
        let file = url(id)
        let expected = channel(id)?.room ?? (id == Library.firstPage ? nil : id)
        guard FileManager.default.fileExists(atPath: file.path) else {
            // A never-edited PDF sheet has no journal.
            return Page(id: expected ?? id)
        }
        return try PageStore.snapshot(at: file, expected: expected)
    }
}
