//
//  AccountCache.swift
//  finup
//

import Foundation

/// Last confirmed reading of the account, so the app opens without internet.
/// A copy only: file protection on, out of backups, removed on sign out.
struct AccountCache: Sendable {
    struct Snapshot: Codable {
        let state: AccountState
        let updatedAt: Date
    }

    var url = URL.applicationSupportDirectory.appending(path: "Conta/estado.json")

    /// `nil` when there is none or it cannot be read.
    func load() -> Snapshot? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
    }

    func save(_ snapshot: Snapshot) throws {
        var folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try JSONEncoder().encode(snapshot).write(to: url, options: [.atomic, .completeFileProtection])
    }

    func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}
