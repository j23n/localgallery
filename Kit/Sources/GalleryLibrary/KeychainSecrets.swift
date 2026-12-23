#if canImport(Security)
import Foundation
import Security
import SyncKit

/// This device's keys in the Keychain. They never leave the device or get
/// into a backup.
public struct KeychainSecrets: SecretStore {
    private let service: String

    /// - Parameter service: names the library, so that two on one device don't
    ///   share keys.
    public init(service: String) { self.service = service }

    public struct Failure: Error, CustomStringConvertible {
        public let status: OSStatus
        public var description: String { "Keychain: " + (SecCopyErrorMessageString(status, nil) as String? ?? "\(status)") }
    }

    /// The Mac has two Keychains. The one that iOS has too needs an app that's
    /// signed with a team, so a build without one uses the login Keychain.
    /// Such a build may not write to the first one, but when it reads there,
    /// the item is only missing.
    private func item(_ name: String, isLogin: Bool) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name, kSecUseDataProtectionKeychain: !isLogin]
    }

    private func run(_ body: (_ isLogin: Bool) -> OSStatus) -> OSStatus {
        let status = body(false)
        #if os(macOS)
        if status == errSecMissingEntitlement || status == errSecItemNotFound { return body(true) }
        #endif
        return status
    }

    public func read(_ name: String) throws -> Data? {
        var result: CFTypeRef?
        let status = run { isLogin in
            var query = item(name, isLogin: isLogin)
            query[kSecReturnData] = true
            return SecItemCopyMatching(query as CFDictionary, &result)
        }
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure(status: status) }
        return data
    }

    public func write(_ name: String, _ data: Data) throws {
        let status = run { isLogin in
            let query = item(name, isLogin: isLogin)
            let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
            guard status == errSecItemNotFound else { return status }
            var new = query
            new[kSecValueData] = data
            if !isLogin { new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly }
            return SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    public func remove(_ name: String) throws {
        let status = run { SecItemDelete(item(name, isLogin: $0) as CFDictionary) }
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}
#endif
