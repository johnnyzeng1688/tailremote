import Foundation
import Security

/// Remembers one access token per host origin (scheme://host[:port]).
protocol TokenStoring: AnyObject {
    func token(for origin: String) -> String?
    @discardableResult func set(_ token: String, for origin: String) -> Bool
    func remove(for origin: String)
    func removeAll()
}

/// Keychain storage. Items stay on this device: they are not synced to iCloud and are
/// not restored onto another device from a backup.
final class KeychainTokenStore: TokenStoring {
    private let service: String

    init(service: String = "tailremote.viewer.host-token") {
        self.service = service
    }

    private func query(_ origin: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        if let origin { query[kSecAttrAccount as String] = origin }
        return query
    }

    func token(for origin: String) -> String? {
        var query = query(origin)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func set(_ token: String, for origin: String) -> Bool {
        let values: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(query(origin) as CFDictionary, values as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        let item = query(origin).merging(values) { _, new in new }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func remove(for origin: String) {
        SecItemDelete(query(origin) as CFDictionary)
    }

    func removeAll() {
        SecItemDelete(query(nil) as CFDictionary)
    }
}

/// Decides which token to offer when the host answers 401 during one viewer session.
///
/// The host's login cookie has no expiry, so WebKit drops it when the app's process ends.
/// The bridge script then asks here for a token and posts it to /api/auth. A token the host
/// refuses is never offered twice, so a rotated token can't cause a retry loop (or trip
/// the host's limit of five failed attempts per minute).
@MainActor
final class TokenSession {
    enum Notice: Equatable {
        /// The host refused the token: it was rotated, or an old QR code was scanned.
        case rejected
        /// The host is refusing all attempts for up to a minute. The token is kept.
        case rateLimited
        /// Connected, but the Keychain refused to store the token.
        case notSaved
    }

    var onNotice: ((Notice) -> Void)?

    private let origin: String
    private let store: TokenStoring
    /// From the QR code or link that opened this session; saved once the host accepts it.
    private var scanned: String?
    private var refused: Set<String> = []

    init(origin: String, scanned: String?, store: TokenStoring) {
        self.origin = origin
        self.scanned = scanned
        self.store = store
    }

    func nextCandidate() -> String? {
        [scanned, store.token(for: origin)].compactMap { $0 }.first { !refused.contains($0) }
    }

    /// Reports the HTTP status /api/auth gave for `token` (0 = no answer).
    /// Returns another token to try, if there is one.
    func finished(_ token: String, status: Int) -> String? {
        switch status {
        case 200..<300:
            accepted(token)
            return nil
        case 401:
            refused.insert(token)
            if scanned == token { scanned = nil }
            if store.token(for: origin) == token { store.remove(for: origin) }
            let next = nextCandidate()
            if next == nil { onNotice?(.rejected) }
            return next
        case 429:
            onNotice?(.rateLimited)
            return nil
        default:
            return nil
        }
    }

    /// The host accepted this token, whether it was offered from here or typed into the page.
    func accepted(_ token: String) {
        refused.remove(token)
        scanned = nil
        if store.token(for: origin) == token { return }
        if !store.set(token, for: origin) { onNotice?(.notSaved) }
    }
}
