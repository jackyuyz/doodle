import Foundation
import Security

/// Only this metadata crosses the actor boundary into the settings and Ask AI views.
struct KeyList: Sendable {
    struct Entry: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        var remembered: Bool
    }
    fileprivate(set) var entries: [Entry] = []
    fileprivate(set) var activeID: String?
    fileprivate(set) var revision = UUID()
    var active: Entry? { entries.first { $0.id == activeID } }
}

actor DeviceKey {
    static let shared: DeviceKey = {
        #if DEBUG
        if let id = ProcessInfo.processInfo.environment["DOODLE_TEST_PAGE"], UUID(uuidString: id) != nil {
            return DeviceKey(account: "Test-" + id)
        }
        #endif
        return DeviceKey()
    }()

    enum Change: Sendable {
        case add(name: String, secret: String, remember: Bool)
        case activate(String)
        case remember(Bool)
        case replace(String)
        case remove
    }

    private let keychain: OpenAIKeychain
    private let preference: String
    private var session = [String: String]()
    private var current: KeyList?

    init(account: String = "OpenAI") {
        let service = account == "OpenAI" ? "com.doodlenotes.openai" : "com.doodlenotes.openai.test." + account
        keychain = OpenAIKeychain(service: service)
        preference = service + ".activeID"
    }

    func list() throws -> KeyList {
        if let current { return current }
        var list = KeyList()
        list.entries = try keychain.entries()
        // Only a pre-upgrade single-key install starts out implicitly selected.
        // An empty marker means the active profile was removed or was temporary.
        let stored = UserDefaults.standard.string(forKey: preference)
        let id = stored ?? OpenAIKeychain.legacyID
        list.activeID = list.entries.first { $0.id == id }?.id
        current = list
        return list
    }

    private func validated(_ raw: String) throws -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 1024,
              value.utf8.allSatisfy({ (33...126).contains($0) }) else { throw AIError.invalidKey }
        return value
    }

    private func label(_ raw: String, secret: String, entries: [KeyList.Entry]) throws -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        func used(_ value: String) -> Bool {
            entries.contains { $0.name.caseInsensitiveCompare(value) == .orderedSame }
        }
        if name.isEmpty {
            var n = 1
            while used("Key \(n)") { n += 1 }
            name = "Key \(n)"
        }
        guard name.count <= 40, !name.contains(secret), !name.lowercased().contains("sk-"),
              name.rangeOfCharacter(from: .controlCharacters) == nil, !used(name) else {
            throw AIError.invalidLabel
        }
        return name
    }

    /// Serial, non-suspending updates. Publish a new selection only after the
    /// corresponding Keychain operation succeeds.
    func change(_ change: Change, from previous: KeyList) throws -> KeyList {
        var next = try list()
        guard next.revision == previous.revision else { throw AIError.selectionChanged }
        switch change {
        case let .add(rawName, raw, remember):
            let key = try validated(raw)
            let name = try label(rawName, secret: key, entries: next.entries)
            let entry = KeyList.Entry(id: UUID().uuidString, name: name, remembered: remember)
            if remember { try keychain.add(entry, value: key) }
            else { session[entry.id] = key }
            next.entries.append(entry)
            next.activeID = entry.id
        case .activate(let id):
            guard next.entries.contains(where: { $0.id == id }) else { throw AIError.missingKey }
            next.activeID = id
        case .replace, .remember, .remove:
            guard let index = next.entries.firstIndex(where: { $0.id == next.activeID }) else {
                throw AIError.missingKey
            }
            let entry = next.entries[index]
            switch change {
            case .replace(let raw):
                let key = try validated(raw)
                if entry.remembered { try keychain.replace(entry.id, value: key) }
                else { session[entry.id] = key }
            case .remember(let remember):
                guard remember != entry.remembered else { return next }
                if remember {
                    guard let key = session[entry.id] else { throw AIError.missingKey }
                    try keychain.add(entry, value: key)
                    session[entry.id] = nil
                } else {
                    let key = try keychain.read(entry.id)
                    try keychain.remove(entry.id)
                    session[entry.id] = key
                }
                next.entries[index].remembered = remember
            case .remove:
                if entry.remembered { try keychain.remove(entry.id) }
                session[entry.id] = nil
                next.entries.remove(at: index)
                next.activeID = nil
            default: throw AIError.selectionChanged
            }
        }
        next.revision = UUID()
        // Never persist a session key, its name, or even its ID.
        UserDefaults.standard.set(next.active?.remembered == true ? next.activeID : "", forKey: preference)
        current = next
        return next
    }

    func read(for selection: KeyList) throws -> String {
        let latest = try list()
        guard latest.revision == selection.revision else { throw AIError.selectionChanged }
        guard let entry = latest.active else { throw AIError.missingKey }
        if entry.remembered { return try keychain.read(entry.id) }
        guard let key = session[entry.id] else { throw AIError.missingKey }
        return key
    }
}

struct OpenAIKeychain {
    static let legacyID = "OpenAI"
    let service: String
    private let prefix = "Doodle OpenAI · "

    private func query(_ id: String? = nil) throws -> [String: Any] {
        #if os(macOS)
        // Detect a rebuild replacing the running Mac bundle before accessing a password.
        let flags = SecCSFlags(rawValue: 0)
        var code: SecCode?
        let result = SecCodeCopySelf(flags, &code)
        guard result == errSecSuccess, let code else { throw AIError.keychain(result) }
        let status = SecCodeCheckValidity(code, flags, nil)
        guard status == errSecSuccess else { throw AIError.keychain(status) }
        #endif
        var item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: false
        ]
        if let id { item[kSecAttrAccount as String] = id }
        return item
    }

    func entries() throws -> [KeyList.Entry] {
        var search = try query()
        search[kSecMatchLimit as String] = kSecMatchLimitAll
        search[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw AIError.keychain(status) }
        guard let rows = result as? [[String: Any]] else { throw AIError.keychain(errSecDecode) }
        return rows.compactMap { row -> KeyList.Entry? in
            guard let id = row[kSecAttrAccount as String] as? String else { return nil }
            if id == Self.legacyID { return .init(id: id, name: "Default", remembered: true) }
            guard UUID(uuidString: id) != nil, let label = row[kSecAttrLabel as String] as? String,
                  label.hasPrefix(prefix) else { return nil }
            return .init(id: id, name: String(label.dropFirst(prefix.count)), remembered: true)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func add(_ entry: KeyList.Entry, value: String) throws {
        var item = try query(entry.id)
        item[kSecAttrLabel as String] = prefix + entry.name
        item[kSecValueData as String] = Data(value.utf8)
        #if os(iOS)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw AIError.keychain(status) }
    }

    func replace(_ id: String, value: String) throws {
        let update = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(try query(id) as CFDictionary, update as CFDictionary)
        guard status == errSecSuccess else { throw AIError.keychain(status) }
    }

    func remove(_ id: String) throws {
        let status = SecItemDelete(try query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AIError.keychain(status) }
    }

    func read(_ id: String) throws -> String {
        var lookup = try query(id)
        lookup[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &value)
        if status == errSecItemNotFound { throw AIError.missingKey }
        guard status == errSecSuccess else { throw AIError.keychain(status) }
        guard let data = value as? Data, let key = String(data: data, encoding: .utf8),
              !key.isEmpty else { throw AIError.keychain(errSecDecode) }
        return key
    }
}
