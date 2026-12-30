import Foundation
import CryptoKit
import Security

/// Private relay invitation. Never include this value in logs or notebook data.
public struct Pairing: Sendable {
    public let host: String
    public let room: UUID
    public let port: Int
    let address: URL
    let pin: String
    let token: String

    /// Only scope an authenticated base pairing. Older relays reject this URL
    /// before any page operation can enter the legacy channel.
    public func channel(_ id: UUID) -> Pairing {
        Pairing(base: self, id: id)
    }

    private init(base: Pairing, id: UUID) {
        host = base.host
        port = base.port
        address = base.address.appending(path: id.uuidString)
        room = id
        pin = base.pin
        token = base.token
    }

    public init(_ invitation: String) throws {
        let fields = invitation.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "|")
        guard fields.count == 4, let port = UInt16(fields[1]), port > 0,
              fields[0].utf8.count < 254,
              fields[0].components(separatedBy: ".").allSatisfy({ label in
                  (1...63).contains(label.utf8.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
                  && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }),
              fields[2...3].allSatisfy({ $0.count == 64 && $0.allSatisfy(\.isHexDigit) }),
              let url = URL(string: "wss://\(fields[0].lowercased()):\(port)/sync") else { throw SyncError.invalidPairing }
        self.port = Int(port)
        host = fields[0].lowercased()
        address = url
        pin = fields[2]
        token = fields[3]
        let bytes = Array(SHA256.hash(data: Data((fields[2] + fields[3]).utf8)))
        room = bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

private final class RelayTrust: NSObject, URLSessionWebSocketDelegate {
    let pairing: Pairing
    init(_ pairing: Pairing) { self.pairing = pairing }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host == pairing.host, let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else { return (.cancelAuthenticationChallenge, nil) }
        let fingerprint = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
            .map { String(format: "%02x", $0) }.joined()
        guard fingerprint == pairing.pin else { return (.cancelAuthenticationChallenge, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest)
        async -> URLRequest? { nil }
}

struct RelayMessage: Codable {
    let kind: String
    var seq: Int?
    var operation: String?
    var payload: Data?

    func send(on socket: URLSessionWebSocketTask) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let bytes = try encoder.encode(self)
        guard bytes.count <= 8 * 1024 * 1024 else { throw SyncError.invalidMessage }
        try await socket.send(.string(String(decoding: bytes, as: UTF8.self)))
    }
}

public enum SyncEvent: Sendable {
    case connecting, offline, sending, synced, rejected, historyMismatch
    case received(Page)
}

/// One task per open page. Only durable store changes enter the wire protocol.
public struct SyncSession: Sendable {
    public let store: PageStore
    public let pairing: Pairing
    private let event: @Sendable (SyncEvent) async -> Void

    public init(store: PageStore, pairing: Pairing, event: @escaping @Sendable (SyncEvent) async -> Void) {
        self.store = store
        self.pairing = pairing
        self.event = event
    }

    /// A one-shot fetch must distinguish a completed replay from cancellation
    /// or rejection, including when the page has no outgoing changes.
    public func catchUp() async throws {
        guard await store.load().id == pairing.room else { throw SyncError.invalidPairing }
        try await connect(untilSynced: true)
        try Task.checkCancellation()
    }

    public func run() async {
        // A previous task may have persisted an event just as it was cancelled.
        let latest = await store.load()
        guard latest.id == pairing.room else { await event(.rejected); return }
        await event(.received(latest))
        var delay = 1
        while !Task.isCancelled {
            await event(.connecting)
            do {
                try await connect(untilSynced: false)
            }
            catch SyncError.historyMismatch { await event(.historyMismatch); return }
            catch is SyncError { await event(.rejected); return }
            catch {
                guard !Task.isCancelled else { return }
                await event(.offline)
                try? await Task.sleep(for: .seconds(delay))
                delay = min(8, delay * 2)
            }
        }
    }

    private func connect(untilSynced: Bool) async throws {
        let (session, socket) = pairing.openSocket()
        defer { session.invalidateAndCancel() }
        let (wake, signal) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        defer { signal.finish() }
        try await withTaskCancellationHandler {
            try await store.hello().send(on: socket)
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    var ready = false
                    while !Task.isCancelled {
                        guard case let .string(json) = try await socket.receive() else { throw SyncError.invalidMessage }
                        let m = try JSONDecoder().decode(RelayMessage.self, from: Data(json.utf8))
                        guard let seq = m.seq else { throw SyncError.invalidMessage }
                        switch m.kind {
                        case "historyMismatch": throw SyncError.historyMismatch
                        case "ready":
                            guard !ready, try await store.cursor() == seq else { throw SyncError.missingSequence }
                            ready = true
                            await store.observeCommits(signal)
                            signal.yield()
                        case "change":
                            guard let op = m.operation, UUID(uuidString: op) != nil, let bytes = m.payload
                            else { throw SyncError.invalidMessage }
                            let packet = ChangePacket(operation: op, payload: bytes)
                            if let update = try await store.receive(packet, sequence: seq) {
                                await event(.received(update))
                            }
                            if ready { signal.yield() }
                        default: throw SyncError.invalidMessage
                        }
                    }
                }
                group.addTask {
                    var lastSent: String?
                    for await _ in wake {
                        guard let packet = try await store.pending(limit: 1).first else {
                            lastSent = nil
                            await event(.synced)
                            if untilSynced { return }
                            continue
                        }
                        guard lastSent != packet.operation else { continue }
                        lastSent = packet.operation
                        await event(.sending)
                        try await RelayMessage(kind: "push", operation: packet.operation, payload: packet.payload).send(on: socket)
                    }
                }
                group.addTask {
                    while !Task.isCancelled {
                        try await Task.sleep(for: .seconds(5))
                        // A missed pong must not leave a half-open socket indefinitely.
                        let timeout = Task {
                            try await Task.sleep(for: .seconds(8))
                            socket.cancel(with: .goingAway, reason: nil)
                        }
                        defer { timeout.cancel() }
                        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
                            socket.sendPing { error in
                                if let error { reply.resume(throwing: error) }
                                else { reply.resume() }
                            }
                        }
                    }
                }
                defer {
                    socket.cancel(with: .goingAway, reason: nil)
                    group.cancelAll()
                }
                try await group.next()
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}

extension Pairing {
    func openSocket() -> (URLSession, URLSessionWebSocketTask) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: RelayTrust(self), delegateQueue: nil)
        var request = URLRequest(url: address)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 8 * 1024 * 1024
        socket.resume()
        return (session, socket)
    }
}

extension Pairing {
    /// Check the pinned relay and the last durable receipt without replaying
    /// content, uploading pending changes or creating a new local journal.
    public func verify(historyAt url: URL) async throws {
        let check = try PageStore.check(at: url)
        try Task.checkCancellation()
        let (session, socket) = openSocket()
        defer { session.invalidateAndCancel() }
        try await withTaskCancellationHandler {
            try await check.send(on: socket)
            let response = try await socket.nextMessage()
            if response.kind == "historyMismatch" { throw SyncError.historyMismatch }
            guard response.kind == "verified", let last = response.seq, last >= (check.seq ?? 0)
            else { throw SyncError.invalidMessage }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }

    /// Most pages of a newly imported workbook have no ink. A ready response at
    /// zero proves this page needs no local journal for the offline snapshot.
    public func hasHistory() async throws -> Bool {
        let (session, socket) = openSocket()
        defer { session.invalidateAndCancel() }
        return try await withTaskCancellationHandler {
            try await RelayMessage(kind: "hello", seq: 0).send(on: socket)
            let message = try await socket.nextMessage()
            switch (message.kind, message.seq) {
            case ("ready", 0): return false
            case ("change", 1): return true
            default: throw SyncError.invalidMessage
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}

extension URLSessionWebSocketTask {
    func nextMessage() async throws -> RelayMessage {
        let timeout = Task {
            try await Task.sleep(for: .seconds(25))
            cancel(with: .goingAway, reason: nil)
        }
        defer { timeout.cancel() }
        guard case let .string(json) = try await receive() else { throw SyncError.invalidMessage }
        return try JSONDecoder().decode(RelayMessage.self, from: Data(json.utf8))
    }
}
