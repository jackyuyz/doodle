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

    /// Flush offline edits even if their page is no longer in front. Only one
    /// additional drawing is opened at a time, including recoverable trash.
    func flush(_ pages: [UUID], event: @escaping @Sendable (SyncEvent) async -> Void) async throws {
        for id in pages {
            try Task.checkCancellation()
            guard let pair = channel(id), try PageStore.hasPending(at: url(id)) else { continue }
            let store = try open(id)
            await SyncSession(store: store, pairing: pair) { state in
                switch state {
                case .offline, .rejected, .sending: await event(state)
                default: break
                }
            }.run(untilSynced: true)
            try Task.checkCancellation()
            guard try await store.pending(limit: 1).isEmpty else { throw SyncError.invalidMessage }
        }
        await event(.synced)
    }
}
