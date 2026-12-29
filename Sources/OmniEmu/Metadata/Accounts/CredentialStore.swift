import Foundation
import Security

/// Where the sources' sign-in values are kept, per agent id.
protocol CredentialStore: Sendable {
    func credentials(for agentID: String) -> AgentCredentials?
    func save(_ credentials: AgentCredentials, for agentID: String) throws
    func remove(for agentID: String)
}

enum CredentialStoreError: LocalizedError, Equatable {
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .keychain(let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            return String(localized: "The keychain refused to save the sign-in: \(message)")
        }
    }
}

/// Takes over sign-ins saved under another service name.
protocol CredentialAdopting: Sendable {
    func adoptCredentials(from oldService: String)
}

/// Keeps each agent's credentials as one generic password item in the
/// login keychain, so secrets never land in config.plist. Reads are cached:
/// the agents ask for every game, and this store is the only writer.
final class KeychainCredentialStoreImpl: CredentialStore, CredentialAdopting, @unchecked Sendable {
    private let service: String
    private let lock = NSLock()
    private var cache: [String: AgentCredentials?] = [:]

    init(service: String = "com.tlee.OmniEmu.metadata-sources") {
        self.service = service
    }

    func credentials(for agentID: String) -> AgentCredentials? {
        lock.withLock {
            if let cached = cache[agentID] { return cached }
            let loaded = read(agentID)
            cache[agentID] = .some(loaded)
            return loaded
        }
    }

    func save(_ credentials: AgentCredentials, for agentID: String) throws {
        let data = try JSONEncoder().encode(credentials)
        try lock.withLock {
            let query = baseQuery(agentID)
            let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if update == errSecItemNotFound {
                var item = query
                item[kSecValueData as String] = data
                item[kSecAttrLabel as String] = "OmniEmu metadata source (\(agentID))"
                let added = SecItemAdd(item as CFDictionary, nil)
                guard added == errSecSuccess else { throw CredentialStoreError.keychain(added) }
            } else if update != errSecSuccess {
                throw CredentialStoreError.keychain(update)
            }
            cache[agentID] = .some(credentials)
        }
    }

    func remove(for agentID: String) {
        lock.withLock {
            SecItemDelete(baseQuery(agentID) as CFDictionary)
            cache[agentID] = .some(nil)
        }
    }

    func adoptCredentials(from oldService: String) {
        let old: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: oldService]
        let status = lock.withLock {
            cache = [:]
            return SecItemUpdate(old as CFDictionary, [kSecAttrService as String: service] as CFDictionary)
        }
        guard status != errSecSuccess, status != errSecItemNotFound else { return }
        NSLog("OmniEmu: cannot take over the metadata sign-ins (%d); they have to be entered again", status)
    }

    private func read(_ agentID: String) -> AgentCredentials? {
        var query = baseQuery(agentID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(AgentCredentials.self, from: data)
    }

    private func baseQuery(_ agentID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: agentID,
        ]
    }
}
