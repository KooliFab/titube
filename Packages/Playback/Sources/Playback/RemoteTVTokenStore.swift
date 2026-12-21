import Foundation
import Security

/// Where the TV receiver's access token (`TITUBE_TV_TOKEN`) is kept. An empty string means no token.
public protocol RemoteTVTokenStore: Sendable {
    func load() -> String
    func save(_ token: String)
}

/// Keeps the token in the Keychain, on this device only.
public struct RemoteTVKeychainTokenStore: RemoteTVTokenStore {
    private let service: String

    public init(service: String = (Bundle.main.bundleIdentifier ?? "org.titube.app") + ".tv-receiver") {
        self.service = service
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "access-token"]
    }

    public func load() -> String {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    public func save(_ token: String) {
        guard !token.isEmpty else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// Keeps the token in memory only, for tests and UI fixtures.
public final class RemoteTVMemoryTokenStore: RemoteTVTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String

    public init(token: String = "") {
        self.token = token
    }

    public func load() -> String { lock.withLock { token } }
    public func save(_ token: String) { lock.withLock { self.token = token } }
}
