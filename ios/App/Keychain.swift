import Foundation
import Security

/// تخزين كلمات مرور قوائم Xtream في Keychain فقط، لا في
/// UserDefaults ولا في السجلات. بقية بيانات القائمة (الاسم
/// والهوست واسم المستخدم) بيانات عادية في UserDefaults.
enum KeychainStore {
    private static let service = "com.abra.owntv.ios.playlists"

    static func setPassword(_ password: String, for playlistID: UUID) {
        let account = playlistID.uuidString
        deletePassword(for: playlistID)
        guard !password.isEmpty, let data = password.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func password(for playlistID: UUID) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: playlistID.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    static func deletePassword(for playlistID: UUID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: playlistID.uuidString
        ]
        SecItemDelete(query as CFDictionary)
    }
}
