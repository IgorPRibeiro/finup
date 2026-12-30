//
//  KeychainItem.swift
//  finup
//

import Foundation
import os
import Security

protocol SecretStoring: Sendable {
    /// `nil` = nothing saved. Throwing = could not tell (e.g. device locked).
    func read() throws -> Data?
    func write(_ data: Data) throws
    func delete() throws
}

/// One generic-password item, readable only while this device is unlocked.
struct KeychainItem: SecretStoring {
    struct Failure: Error { let status: OSStatus }

    let service: String
    let account: String

    #if DEBUG
    /// RAM only, for unsigned binaries (`CODE_SIGNING_ALLOWED=NO`), where the
    /// simulator answers `errSecMissingEntitlement` (-34018).
    private static let unsignedMemoryFallback = OSAllocatedUnfairLock(initialState: [String: Data]())
    private var fallbackKey: String { service + "|" + account }
    #endif

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    func read() throws -> Data? {
        var query = query
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        #if DEBUG
        if status == errSecMissingEntitlement { return Self.unsignedMemoryFallback.withLock { $0[fallbackKey] } }
        #endif
        guard status == errSecSuccess, let data = item as? Data else { throw Failure(status: status) }
        return data
    }

    func write(_ data: Data) throws {
        // Update first: deleting and then failing to add would lose the item.
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            add[kSecValueData] = data
            status = SecItemAdd(add as CFDictionary, nil)
        }
        #if DEBUG
        if status == errSecMissingEntitlement {
            Self.unsignedMemoryFallback.withLock { $0[fallbackKey] = data }
            return
        }
        #endif
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func delete() throws {
        #if DEBUG
        _ = Self.unsignedMemoryFallback.withLock { $0.removeValue(forKey: fallbackKey) }
        #endif
        let status = SecItemDelete(query as CFDictionary)
        #if DEBUG
        if status == errSecMissingEntitlement { return }
        #endif
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}
