import FleetBridgeCore
import Foundation
import Security

protocol DesktopFleetCredentials {
    func load() throws -> PhonePairing?
    func save(_ pairing: PhonePairing) throws
    func remove() throws
}

struct KeychainDesktopFleetCredentials: DesktopFleetCredentials {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "dev.commandore.macos",
         kSecAttrAccount as String: "published-fleet"]
    }

    func load() throws -> PhonePairing? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw DesktopFleetError.keychain }
        return try PhonePairing.decode(data)
    }

    func save(_ pairing: PhonePairing) throws {
        let data = try pairing.encoded()
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "Commandore published fleet"
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw DesktopFleetError.keychain }
        } else if status != errSecSuccess {
            throw DesktopFleetError.keychain
        }
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw DesktopFleetError.keychain }
    }
}

enum DesktopFleetError: LocalizedError {
    case keychain, missingPairing, invalidPairing

    var errorDescription: String? {
        switch self {
        case .keychain: return "Commandore could not access the saved pairing in Keychain."
        case .missingPairing: return "Pair with a publishing Mac in Fleet settings."
        case .invalidPairing: return "Use the pairing code from the publishing Mac’s iPhone & iPad settings."
        }
    }
}
