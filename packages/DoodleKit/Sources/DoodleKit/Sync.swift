import Foundation
import CryptoKit
import Security

/// Private relay invitation. Never include this value in logs or notebook data.
public struct Pairing: Sendable {
    public let host: String
    public let room: UUID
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
        address = base.address.appending(path: id.uuidString)
        room = id
        pin = base.pin
        token = base.token
    }

    public init(_ invitation: String) throws {
        let fields = invitation.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "|")
        guard fields.count == 4, let port = UInt16(fields[1]), port > 0,
              !fields[0].isEmpty, fields[0].utf8.count < 254,
              fields[0].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
              fields[2...3].allSatisfy({ $0.count == 64 && $0.allSatisfy(\.isHexDigit) }),
              let url = URL(string: "wss://\(fields[0]):\(port)/sync") else { throw SyncError.invalidPairing }
        host = fields[0]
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

private struct Message: Codable {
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
    case connecting, offline, sending, synced, rejected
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

    public func run(untilSynced: Bool = false) async {
        // A previous task may have persisted an event just as it was cancelled.
        let latest = await store.load()
        guard latest.id == pairing.room else { await event(.rejected); return }
        await event(.received(latest))
        var delay = 1
        while !Task.isCancelled {
            await event(.connecting)
            do {
                try await connect(untilSynced: untilSynced)
                if untilSynced { return }
            }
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
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: RelayTrust(pairing), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: pairing.address)
        request.setValue("Bearer " + pairing.token, forHTTPHeaderField: "Authorization")
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 8 * 1024 * 1024
        socket.resume()
        let (wake, signal) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        defer { signal.finish() }
        try await withTaskCancellationHandler {
            try await Message(kind: "hello", seq: store.cursor()).send(on: socket)
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    var ready = false
                    while !Task.isCancelled {
                        guard case let .string(json) = try await socket.receive() else { throw SyncError.invalidMessage }
                        let m = try JSONDecoder().decode(Message.self, from: Data(json.utf8))
                        guard let seq = m.seq else { throw SyncError.invalidMessage }
                        switch m.kind {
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
                        try await Message(kind: "push", operation: packet.operation, payload: packet.payload).send(on: socket)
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
