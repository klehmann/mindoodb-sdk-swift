import Foundation
import Security

/// Protects the keys of the database. Random, and only in the keychain of this device.
enum Password {
    static func get() throws -> String {
        let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "mindoodb", kSecAttrAccount: "password"]
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data { return String(decoding: data, as: UTF8.self) }
        guard status == errSecItemNotFound else { throw Problem(status: status) }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw Problem(status: errSecParam) }
        let new = Data(bytes).base64EncodedString()
        let added = SecItemAdd(item.merging([
            kSecValueData: Data(new.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 } as CFDictionary, nil)
        guard added == errSecSuccess else { throw Problem(status: added) }
        return new
    }
    struct Problem: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "The keychain refused: \(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")" }
    }
}
