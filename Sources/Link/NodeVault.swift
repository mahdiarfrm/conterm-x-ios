import Foundation
import Security

/// What makes this device the same one to Tailscale. iOS deletes the app's
/// folder along with the app, and a node that begins without it joins the
/// tailnet as another device. The Keychain outlives the app.
struct NodeVault: Sendable {
    var load: @Sendable () -> Data?
    /// Nil forgets it.
    var save: @Sendable (Data?) -> Void

    static let none = NodeVault(load: { nil }, save: { _ in })
    static let keychain = NodeVault(load: {
        var out: CFTypeRef?
        let ask = item.merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 }
        return SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }, save: { d in
        guard let d else { SecItemDelete(item as CFDictionary); return }
        // Not for another device: two with one identity would push each other out.
        let what: [String: Any] = [kSecValueData as String: d, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(item as CFDictionary, what as CFDictionary) == errSecItemNotFound {
            SecItemAdd(item.merging(what) { $1 } as CFDictionary, nil)
        }
    })
    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.conterm-x.tailnet", kSecAttrAccount as String: "node"]
    }
}
