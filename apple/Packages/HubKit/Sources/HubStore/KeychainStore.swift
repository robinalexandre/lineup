import Foundation
import HubAPI
import Security
import os

/// Raw secret storage by account name. The Keychain in the app; memory in tests and previews.
public protocol SecretStorage: Sendable {
    func data(for account: String) throws -> Data?
    func set(_ data: Data, for account: String) throws
    func remove(_ account: String) throws
}

/// The pairing's secrets (ARCHITECTURE §7): the device token and the server host.
public struct KeychainStore: Sendable {
    public static var service: String { LineupIdentity.keychainService }

    public struct Pairing: Codable, Sendable, Hashable {
        public var host: String
        public var token: String
        /// The id `POST /devices/pair` gave this device, for `DELETE /devices/{me}`.
        public var deviceID: String?
        /// The paired hub's id at the push relay (docs/hub-api.md §11.4), from
        /// `PUT /devices/me/push` or `GET /about`: a relayed push from any other hub is dropped.
        public var relayHub: String?

        public init(host: String, token: String, deviceID: String? = nil, relayHub: String? = nil) {
            self.host = host
            self.token = token
            self.deviceID = deviceID
            self.relayHub = relayHub
        }
    }

    private static let account = "pairing"
    private let storage: any SecretStorage

    public init(storage: any SecretStorage) {
        self.storage = storage
    }

    /// The shared Keychain of the app and its extensions.
    public static func shared(accessGroup: String? = nil) -> KeychainStore {
        KeychainStore(storage: KeychainBackend(service: service, accessGroup: accessGroup))
    }

    /// Whether the device is paired: `nil` only when no pairing is stored. It throws when the
    /// Keychain cannot answer (before the first unlock, a missing entitlement), which is not
    /// "unpaired": the app shell decides paired or unpaired from this, never from `token()`.
    public func pairing() throws -> Pairing? {
        guard let data = try storage.data(for: Self.account) else { return nil }
        return try? JSONDecoder().decode(Pairing.self, from: data)
    }

    /// The token for a request's `Authorization` header only: every Keychain error reads as
    /// `nil` here, so the request is not sent and fails as `notPaired`.
    public func token() -> String? {
        (try? pairing())?.token
    }

    /// Pairing with another server, or as another device, drops the Face ID key of the last pairing.
    public func save(_ pairing: Pairing) throws {
        if let last = try? self.pairing(), last.host != pairing.host || last.deviceID != pairing.deviceID {
            try? removeProofKey()
        }
        try storage.set(try JSONEncoder().encode(pairing), for: Self.account)
    }

    /// Keeps the paired hub's relay id with the pairing; nothing when unpaired or unchanged. The
    /// id decides which relayed pushes show, so it is taken only from a hub reached over https:
    /// a development server over plain http could be answered by anyone in between.
    public func saveRelayHub(_ relayHub: String) throws {
        guard var pairing = try pairing(), pairing.relayHub != relayHub,
            HubClient.Configuration(host: pairing.host)?.baseURL.scheme == "https"
        else { return }
        pairing.relayHub = relayHub
        try save(pairing)
    }

    public func clear() throws {
        try? removeProofKey()
        try storage.remove(Self.account)
    }

    // MARK: The Face ID / Touch ID key (docs/hub-api.md §2.12)

    /// This device's key for its paired server: `key` is the Secure Enclave's own wrapped form,
    /// which no other device and no app can read, and which signs only after biometrics.
    struct ProofKeyRecord: Codable, Hashable {
        var host: String
        var device: String
        var key: Data
    }

    private static let proofAccount = "proof-key"

    /// The key enrolled with the server this device is paired with now, if any.
    func proofKey() -> ProofKeyRecord? {
        guard let data = try? storage.data(for: Self.proofAccount),
            let record = try? JSONDecoder().decode(ProofKeyRecord.self, from: data)
        else { return nil }
        let pairing = try? pairing()
        guard record.host == pairing?.host ?? "", pairing?.deviceID == nil || pairing?.deviceID == record.device else { return nil }
        return record
    }

    func saveProofKey(_ key: Data, device: String) throws {
        let record = ProofKeyRecord(host: try pairing()?.host ?? "", device: device, key: key)
        try storage.set(try JSONEncoder().encode(record), for: Self.proofAccount)
    }

    public func removeProofKey() throws {
        try storage.remove(Self.proofAccount)
    }
}

public struct KeychainError: Error, Sendable, Hashable {
    public var status: OSStatus

    public init(status: OSStatus) {
        self.status = status
    }

    /// `errSecMissingEntitlement`: an ad hoc signed Mac build (no team, no keychain group) has
    /// no data protection keychain, so it cannot pair (ARCHITECTURE §7). Pairing says so.
    public var isMissingEntitlement: Bool { status == errSecMissingEntitlement }
}

/// A generic password item per account in the data protection Keychain: readable after the
/// first unlock, this device only, never synchronised, in the shared access group when one
/// is given.
///
/// A build without a Keychain entitlement (the ad hoc Mac build) gets
/// `errSecMissingEntitlement`, thrown as is: there is no fallback to the legacy login
/// Keychain, which ignores `kSecAttrAccessible`. That build runs in mock mode only (§7).
public struct KeychainBackend: SecretStorage {
    /// The four Security calls, replaceable in tests so no test touches a real Keychain.
    public struct Calls: Sendable {
        public var copyMatching: @Sendable (_ query: [String: Any]) -> (OSStatus, Data?)
        public var add: @Sendable (_ attributes: [String: Any]) -> OSStatus
        public var update: @Sendable (_ query: [String: Any], _ attributes: [String: Any]) -> OSStatus
        public var delete: @Sendable (_ query: [String: Any]) -> OSStatus

        public init(
            copyMatching: @escaping @Sendable ([String: Any]) -> (OSStatus, Data?),
            add: @escaping @Sendable ([String: Any]) -> OSStatus,
            update: @escaping @Sendable ([String: Any], [String: Any]) -> OSStatus,
            delete: @escaping @Sendable ([String: Any]) -> OSStatus
        ) {
            self.copyMatching = copyMatching
            self.add = add
            self.update = update
            self.delete = delete
        }

        public static let system = Calls(
            copyMatching: { query in
                var result: AnyObject?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                return (status, result as? Data)
            },
            add: { SecItemAdd($0 as CFDictionary, nil) },
            update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
            delete: { SecItemDelete($0 as CFDictionary) })
    }

    public let service: String
    public let accessGroup: String?
    private let calls: Calls

    public init(service: String, accessGroup: String? = nil, calls: Calls = .system) {
        self.service = service
        self.accessGroup = accessGroup
        self.calls = calls
    }

    private static let log = Logger(subsystem: "lineup", category: "keychain")
    private static let missingEntitlementLogged = OSAllocatedUnfairLock(initialState: false)

    private func query(_ account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    /// Logged once per process: the token is read before every request.
    private func failure(_ status: OSStatus) -> KeychainError {
        if status == errSecMissingEntitlement {
            let first = Self.missingEntitlementLogged.withLock { logged in
                defer { logged = true }
                return !logged
            }
            if first {
                let group = accessGroup ?? "the default group"
                Self.log.error("No Keychain entitlement for \(group, privacy: .public): this build cannot pair")
            }
        }
        return KeychainError(status: status)
    }

    public func data(for account: String) throws -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = calls.copyMatching(request)
        switch status {
        case errSecSuccess: return data
        case errSecItemNotFound: return nil
        default: throw failure(status)
        }
    }

    public func set(_ data: Data, for account: String) throws {
        let query = query(account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = calls.update(query, attributes)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw failure(status) }
        let added = calls.add(query.merging(attributes) { $1 })
        guard added == errSecSuccess else { throw failure(added) }
    }

    public func remove(_ account: String) throws {
        let status = calls.delete(query(account))
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
    }
}

/// Secrets held in memory: previews, tests and mock mode.
public final class MemorySecretStorage: SecretStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]

    public init() {}

    public func data(for account: String) throws -> Data? {
        lock.withLock { items[account] }
    }

    public func set(_ data: Data, for account: String) throws {
        lock.withLock { items[account] = data }
    }

    public func remove(_ account: String) throws {
        _ = lock.withLock { items.removeValue(forKey: account) }
    }
}
