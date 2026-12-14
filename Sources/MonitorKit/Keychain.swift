import Foundation
import Security

enum Keychain {
    private static let service = "VPS Bar"

    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    static func save(_ password: String, account: String) throws {
        delete(account: account)
        let status = SecItemAdd(query(account).merging([kSecValueData: Data(password.utf8)]) { $1 } as CFDictionary, nil)
        guard status == errSecSuccess else { throw failure(status) }
    }

    static func password(account: String) throws -> String? {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query(account).merging([kSecReturnData: true]) { $1 } as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw failure(status) }
        return String(decoding: data, as: UTF8.self)
    }

    static func delete(account: String) { SecItemDelete(query(account) as CFDictionary) }

    private static func failure(_ status: OSStatus) -> HubError {
        .message("Keychain: \(SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")")
    }
}
