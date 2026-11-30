import Foundation
import Security

/// Stores access tokens in the login Keychain, one item per account (see `Account.keychainKey`).
enum Keychain {
    static let service = "app.gitmanager.mac.github-token"

    static func token(for username: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: username.lowercased(),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func setToken(_ token: String, for username: String, label: String? = nil) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: username.lowercased(),
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(token.utf8)
        add[kSecAttrLabel as String] = label ?? "Git Manager – \(username)"
        SecItemAdd(add as CFDictionary, nil)
    }

    static func deleteToken(for username: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: username.lowercased(),
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum AppError: LocalizedError {
    case command(String, String)
    case message(String)

    var errorDescription: String? {
        switch self {
        case let .command(what, detail): return detail.isEmpty ? "\(what) failed." : "\(what) failed: \(detail)"
        case let .message(text): return text
        }
    }
}
