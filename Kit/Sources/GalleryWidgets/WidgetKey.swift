import Foundation

#if canImport(Security)
    import Security
#endif

/// Where the key of the `WidgetStore` is.
public enum WidgetKey: Sendable {
    /// In the Keychain, in an access group that only the app and its widgets are in.
    case keychain(group: String)
    /// In a readable file. Only for a build without a team, which has no
    /// access groups.
    case file(URL)

    public struct Failure: Error, CustomStringConvertible {
        public let status: Int32
        public var description: String { "Keychain: \(status)" }
    }

    /// Nil before the app has made it.
    public func read() throws -> Data? {
        switch self {
        case .file(let url):
            return FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        case .keychain(let group):
            #if canImport(Security)
                var query = Self.item(group)
                query[kSecReturnData] = true
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                if status == errSecItemNotFound { return nil }
                guard status == errSecSuccess, let data = result as? Data else { throw Failure(status: status) }
                return data
            #else
                throw Failure(status: 0)
            #endif
        }
    }

    /// For the app: the key, or a new one the first time.
    public func readOrMake() throws -> Data {
        if let key = try read() { return key }
        let key = WidgetStore.newKey()
        switch self {
        case .file(let url):
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try key.write(to: url, options: .atomic)
        case .keychain(let group):
            #if canImport(Security)
                var new = Self.item(group)
                new[kSecValueData] = key
                new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                let status = SecItemAdd(new as CFDictionary, nil)
                guard status == errSecSuccess else { throw Failure(status: status) }
            #endif
        }
        return key
    }

    #if canImport(Security)
        private static func item(_ group: String) -> [CFString: Any] {
            [
                kSecClass: kSecClassGenericPassword, kSecAttrService: "widgets", kSecAttrAccount: "key",
                kSecAttrAccessGroup: group, kSecUseDataProtectionKeychain: true,
            ]
        }
    #endif
}
