import Crypto
import Foundation

#if canImport(Security)
    import Security
#endif

/// Where the key of a `SealedFolder` is.
public enum SealedKey: Sendable {
    /// In the Keychain, in an access group that only the app and its extensions
    /// are in. Each folder has a `service` of its own.
    case keychain(group: String, service: String)
    /// In a readable file. Only for a build without a team, which has no
    /// access groups.
    case file(URL)

    public struct Failure: Error, CustomStringConvertible {
        public let status: Int32
        public var description: String { "Keychain: \(status)" }
    }

    /// 32 random bytes.
    public static func new() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    /// Nil before the app has made it.
    public func read() throws -> Data? {
        switch self {
        case .file(let url):
            return FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        case .keychain(let group, let service):
            #if canImport(Security)
                var query = Self.item(group, service)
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
        let key = Self.new()
        switch self {
        case .file(let url):
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try key.write(to: url, options: .atomic)
        case .keychain(let group, let service):
            #if canImport(Security)
                var new = Self.item(group, service)
                new[kSecValueData] = key
                new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                let status = SecItemAdd(new as CFDictionary, nil)
                guard status == errSecSuccess else { throw Failure(status: status) }
            #endif
        }
        return key
    }

    /// For the app: nothing sealed with it can be read again.
    public func delete() throws {
        switch self {
        case .file(let url):
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        case .keychain(let group, let service):
            #if canImport(Security)
                let status = SecItemDelete(Self.item(group, service) as CFDictionary)
                guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
            #else
                throw Failure(status: 0)
            #endif
        }
    }

    #if canImport(Security)
        private static func item(_ group: String, _ service: String) -> [CFString: Any] {
            [
                kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "key",
                kSecAttrAccessGroup: group, kSecUseDataProtectionKeychain: true,
            ]
        }
    #endif
}
