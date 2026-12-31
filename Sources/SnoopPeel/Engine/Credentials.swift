import Foundation
import Security

/// Stored Apple ID credentials, kept in the iOS Keychain so the user signs in
/// once and the app can silently re-authenticate the ipatool engine whenever
/// its session token expires.
///
/// This is the main thing SnoopPeel adds over the engine it is built on: the
/// underlying ipatool keychain only holds a *session*, which Apple expires
/// often, forcing a fresh interactive login (and a new 2FA code). By keeping
/// the email + password here, `StoreEngine` can retry a failed call once after
/// a transparent re-login, so the user is only prompted for 2FA, not a full
/// sign-in, each time the token lapses.
///
/// Notes:
///  * The password never leaves the device. It lives in the Keychain with
///    `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (not synced to iCloud,
///    not in any backup that leaves the device).
///  * Saving is opt-in: the UI only calls `save` when the user turns on
///    "Stay signed in". Turning it off wipes the item.
struct StoredCredentials: Equatable {
    var email: String
    var password: String
}

enum CredentialStore {
    private static let service = "com.gremlin247.snooppeel.appleid"
    private static let account = "primary"

    /// Whether the user has opted in to saving credentials. Kept separate from
    /// the Keychain item so the toggle state survives even if the item is
    /// cleared (e.g. after a sign-out) without losing the user's preference.
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "SnoopPeel.saveLogin") }
        set { UserDefaults.standard.set(newValue, forKey: "SnoopPeel.saveLogin") }
    }

    static var hasSavedCredentials: Bool { load() != nil }

    @discardableResult
    static func save(_ credentials: StoredCredentials) -> Bool {
        guard let data = try? JSONEncoder().encode([credentials.email, credentials.password]) else {
            return false
        }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func load() -> StoredCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let pair = try? JSONDecoder().decode([String].self, from: data),
              pair.count == 2 else {
            return nil
        }
        return StoredCredentials(email: pair[0], password: pair[1])
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
