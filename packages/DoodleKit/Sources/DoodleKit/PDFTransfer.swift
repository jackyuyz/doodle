import CryptoKit
import Foundation

extension PDFSource {
    // A dedicated opaque relay stream keeps the original out of every page
    // journal. Equal files and chunk indices yield identical retry operations.
    static let block = 512 * 1024

    private func identifier(_ index: Int) -> UUID {
        let hash = SHA256.hash(data: Data("Doodle PDF v1:\(digest):\(index)".utf8))
        var bytes = Array(hash.prefix(16))
        bytes[6] = 0x80 | (bytes[6] & 0x0f) // distinct from random v4 page IDs
        bytes[8] = 0x80 | (bytes[8] & 0x3f)
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    /// A false result means the catalog reached the relay ahead of the file.
    /// Retain complete blocks between attempts. Only publish a verified file.
    public func transfer(in folder: URL, pairing: Pairing, upload: Bool) async throws -> Bool {
        let file = url(in: folder)
        let partial = file.appendingPathExtension("partial")
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        if upload {
            try verify(file)
        } else if manager.fileExists(atPath: file.path), (try? verify(file)) != nil {
            return true
        } else if !manager.fileExists(atPath: partial.path) {
            try Data().write(to: partial, options: .withoutOverwriting)
        }
        let stream = try upload ? FileHandle(forReadingFrom: file) : FileHandle(forUpdating: partial)
        defer { try? stream.close() }
        var offset = 0
        if !upload {
            let length = Int(try stream.seekToEnd())
            if length == byteCount { return try publish(partial, to: file, handle: stream) }
            offset = length > byteCount ? 0 : length / Self.block * Self.block
            try stream.truncate(atOffset: UInt64(offset))
            try stream.seek(toOffset: UInt64(offset))
        }
        let (session, socket) = pairing.channel(identifier(0)).openSocket()
        defer { session.invalidateAndCancel() }
        return try await withTaskCancellationHandler {
            try await RelayMessage(kind: "hello", seq: offset / Self.block).send(on: socket)
            var ready = false
            while offset < byteCount {
                try Task.checkCancellation()
                let index = offset / Self.block + 1
                let length = min(Self.block, byteCount - offset)
                let op = identifier(index).uuidString
                if ready {
                    guard let data = try stream.read(upToCount: length), data.count == length else { throw Problem.damaged }
                    try await RelayMessage(kind: "push", operation: op, payload: data).send(on: socket)
                }
                let message = try await socket.nextMessage()
                if message.kind == "ready" {
                    guard !ready, message.seq == index - 1 else { throw SyncError.missingSequence }
                    guard upload else { return false }
                    ready = true
                    continue
                }
                guard message.kind == "change", message.seq == index, message.operation == op,
                      let bytes = message.payload, bytes.count == length else { throw SyncError.invalidMessage }
                if upload {
                    try stream.seek(toOffset: UInt64(offset))
                    guard try stream.read(upToCount: length) == bytes else { throw Problem.damaged }
                } else {
                    try stream.write(contentsOf: bytes)
                }
                offset += length
            }
            if upload { return true }
            return try publish(partial, to: file, handle: stream)
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }

    private func publish(_ partial: URL, to file: URL, handle: FileHandle) throws -> Bool {
        try handle.synchronize()
        do { try verify(partial) }
        catch {
            try handle.truncate(atOffset: 0)
            throw error
        }
        if FileManager.default.fileExists(atPath: file.path) {
            _ = try FileManager.default.replaceItemAt(file, withItemAt: partial)
        } else {
            try FileManager.default.moveItem(at: partial, to: file)
        }
        return true
    }
}
