//
//  Account.swift
//  finup
//

import Foundation
import UIKit

struct AccountCredentials: Codable, Equatable, Sendable {
    let site: URL
    let email: String
    /// `nil` = the session expired.
    var cookie: String?
}

/// The web account the app reads from and writes to. Without one, the app stays on Core Data.
@MainActor
@Observable
final class Account {
    static let shared = Account()
    static let changed = Notification.Name("AccountChanged")

    private(set) var credentials: AccountCredentials?
    /// Last confirmed reading.
    private(set) var state: AccountState?
    private(set) var updatedAt: Date?
    private(set) var isRefreshing = false
    private(set) var refreshError: AccountError?
    /// The Keychain cannot be read (device locked): not the same as no account.
    private(set) var isUnreadable = false

    var isActive: Bool { credentials != nil || isUnreadable }
    var isExpired: Bool { credentials != nil && credentials?.cookie == nil }

    @ObservationIgnored private let api: AccountAPI
    @ObservationIgnored private let keychain: any SecretStoring
    @ObservationIgnored private let cache: AccountCache
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(api: AccountAPI = AccountAPI(),
         keychain: any SecretStoring = KeychainItem(service: "com.igorpr.finup.account", account: "session"),
         cache: AccountCache = AccountCache()) {
        self.api = api
        self.keychain = keychain
        self.cache = cache
        restore()
        observers = [UIApplication.didBecomeActiveNotification, UIApplication.protectedDataDidBecomeAvailableNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.restore()
                    Task { await self.refresh() }
                }
            }
        }
    }

    /// Reads the session and the cached reading; safe to call again.
    func restore() {
        if credentials == nil {
            do {
                let data = try keychain.read()
                credentials = data.flatMap { try? JSONDecoder().decode(AccountCredentials.self, from: $0) }
                isUnreadable = false
            } catch {
                isUnreadable = true
            }
        }
        if credentials != nil, state == nil, let snapshot = cache.load() {
            state = snapshot.state
            updatedAt = snapshot.updatedAt
        }
        notify()
    }

    /// Becomes active only if both the login and the first reading work.
    func signIn(site: String, email: String, password: String) async throws {
        let site = try AccountAPI.siteURL(site)
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        try await serialized { [self] in
            let cookie = try await api.signIn(site: site, email: email, password: password)
            let fresh = try await api.load(site: site, cookie: cookie)
            let new = AccountCredentials(site: site, email: email, cookie: cookie)
            do { try keychain.write(JSONEncoder().encode(new)) } catch { throw AccountError.storage }
            cache.clear() // whatever was there may belong to another account
            credentials = new
            isUnreadable = false
            refreshError = nil
            confirm(fresh)
        }
    }

    /// A failure keeps the last reading and fills `refreshError`.
    func refresh() async {
        try? await serialized { [self] in
            guard let credentials, let cookie = credentials.cookie else { return }
            isRefreshing = true
            defer { isRefreshing = false }
            do {
                let fresh = try await api.load(site: credentials.site, cookie: cookie)
                refreshError = nil
                confirm(fresh)
            } catch is CancellationError {
            } catch AccountError.expired {
                expire()
            } catch {
                refreshError = error as? AccountError ?? .serverDown
                notify()
            }
        }
    }

    /// Writes on top of the server's CURRENT state, so a stale copy never
    /// overwrites what changed on the site. Returns the ids the server skipped.
    func commit(_ build: @escaping @MainActor (AccountState) async throws -> AccountChanges) async throws -> Set<String> {
        try await serialized { [self] in
            guard let credentials, let cookie = credentials.cookie else { throw AccountError.expired }
            do {
                let fresh = try await api.load(site: credentials.site, cookie: cookie)
                refreshError = nil
                confirm(fresh)
                let changes = try await build(fresh)
                guard !changes.isEmpty else { return [] }
                let skipped = try await api.change(site: credentials.site, cookie: cookie, changes: changes)
                confirm(fresh.applying(changes, skipping: skipped))
                return skipped
            } catch AccountError.expired {
                expire()
                throw AccountError.expired
            }
        }
    }

    /// Removes the session and the cached reading; Core Data is never touched.
    func signOut() async throws {
        try await serialized { [self] in
            if let credentials, let cookie = credentials.cookie {
                // Leaving the device does not depend on the network.
                try? await api.signOut(site: credentials.site, cookie: cookie)
            }
            do { try keychain.delete() } catch { throw AccountError.storage }
            cache.clear()
            credentials = nil
            state = nil
            updatedAt = nil
            refreshError = nil
            isUnreadable = false
            notify()
        }
    }

    private func confirm(_ fresh: AccountState) {
        state = fresh
        let now = Date()
        updatedAt = now
        try? cache.save(.init(state: fresh, updatedAt: now))
        notify()
    }

    private func expire() {
        credentials?.cookie = nil
        refreshError = nil
        // If this fails, the next launch gets another 401 and lands here again.
        if let credentials, let data = try? JSONEncoder().encode(credentials) { try? keychain.write(data) }
        notify()
    }

    private func notify() {
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    /// One operation at a time, so an older reading never lands after a newer change.
    private func serialized<T: Sendable>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = queue
        let task = Task { @MainActor in
            await previous?.value
            return try await work()
        }
        queue = Task { _ = await task.result }
        return try await task.value
    }
}

extension Account {
    /// An entry typed or spoken. `id` comes from the form, so a retry replaces
    /// instead of duplicating. An empty name takes the category's.
    func saveManualEntry(id: UUID, date: Date, name: String, categoryID: String, bankID: String, cents: Int) async throws {
        let id = id.uuidString.lowercased()
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let skipped = try await commit { state in
            guard state.banks.contains(where: { $0.id == bankID }) else { throw AccountWriteProblem.bankGone }
            guard let category = state.categories.first(where: { $0.id == categoryID }) else { throw AccountWriteProblem.categoryGone }
            var changes = AccountChanges()
            changes.put.transactions = [AccountTransaction(
                id: id, date: date.formatted(.iso8601.year().month().day()),
                name: AccountImport.name(name.isEmpty ? category.name : name), categoryId: categoryID, bankId: bankID,
                cents: cents, source: .manual, isTransfer: false, transferSetByUser: false, dedupeKey: nil)]
            return changes
        }
        if skipped.contains(id) { throw AccountError.rejected }
    }

    /// 0 removes the limit. The month budget is the one the site has now.
    func saveDailyLimit(_ cents: Int) async throws {
        _ = try await commit { state in
            var changes = AccountChanges()
            changes.settings = AccountSettings(dailyLimitCents: cents, monthBudgetCents: state.settings.monthBudgetCents)
            return changes
        }
    }
}
