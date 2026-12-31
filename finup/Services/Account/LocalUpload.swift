//
//  LocalUpload.swift
//  finup
//
//  Sends to the account what only exists in Core Data on this iPhone (#62).
//  Core Data is only read.
//

import CoreData
import Foundation

enum LocalUpload {
    static let blockSize = 1_000

    /// One Core Data movement, copied out of the store.
    struct Row: Equatable, Sendable {
        /// Lowercased UUID; also the id in the account.
        var id: String?
        var date: Date?
        var amount: Decimal
        var description: String
        var bankName: String
        var accountLabel: String? = nil
        var isCard = false
        var isTransfer = false
        var transferSetByUser = false
        var externalIdentifier: String? = nil
        var dedupeKey = ""
        var isVoice = false
        var createdAt: Date? = nil

        var origin: Origin { isVoice ? .voice : .account(bankName: bankName, label: accountLabel, isCard: isCard) }
    }

    enum Origin: Hashable, Sendable {
        case account(bankName: String, label: String?, isCard: Bool)
        case voice

        var title: String {
            guard case let .account(bankName, label, isCard) = self else { return VoiceBatchConstants.bankName }
            let name = [bankName, label ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            return (name.isEmpty ? "Banco" : name) + (isCard ? " (cartão)" : "")
        }
    }

    /// The account bank an origin goes to.
    enum Target: Equatable, Sendable {
        case existing(String)
        case new(AccountBank)
    }

    struct OriginSummary: Equatable, Identifiable, Sendable {
        let origin: Origin
        let count: Int
        let suggestion: Target
        /// The "Criar" choice; `nil` once a bank with this origin's id exists.
        var newBank: AccountBank? = nil
        var id: Origin { origin }
        var title: String { origin.title }
    }

    /// Cents, both positive in the usual case (refunds reduce `spent`).
    struct Totals: Equatable, Sendable {
        var income = 0
        var spent = 0
    }

    struct MonthChange: Equatable, Sendable {
        /// "YYYY-MM".
        let month: String
        /// On the iPhone.
        let phone: Totals
        /// What goes plus what the account already had.
        let account: Totals
    }

    struct Plan: Equatable, Sendable {
        /// Banks to create.
        var banks: [AccountBank] = []
        var transactions: [AccountTransaction] = []
        var added: [Origin: Int] = [:]
        var existing: [Origin: Int] = [:]
        /// Rows without id or date (or with a repeated id): they cannot be sent.
        var incomplete = 0
        /// Totals of what goes, by "YYYY-MM".
        var totals: [String: Totals] = [:]
        /// Months whose totals would not match; empty in the usual case.
        var changedMonths: [MonthChange] = []
    }

    struct SendResult: Equatable, Sendable {
        var sent = 0
        /// Refused twice by the server: still only on the iPhone.
        var refused = 0
        var incomplete = 0
    }

    // MARK: - Reading

    /// Every local movement, oldest first.
    static func read(_ context: NSManagedObjectContext) throws -> [Row] {
        try context.performAndWait {
            guard context.persistentStoreCoordinator?.persistentStores.isEmpty == false else {
                throw StatementImportError.storeUnavailable
            }
            let items = try context.fetch(NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction"))
            return items.sorted {
                ($0.date ?? .distantPast, $0.createdAt ?? .distantPast, $0.id?.uuidString ?? "")
                    < ($1.date ?? .distantPast, $1.createdAt ?? .distantPast, $1.id?.uuidString ?? "")
            }.map {
                Row(id: $0.id?.uuidString.lowercased(), date: $0.date, amount: $0.amount?.decimalValue ?? 0,
                    description: $0.transactionDescription ?? "", bankName: $0.bankName ?? "",
                    accountLabel: $0.accountLabel, isCard: $0.isCard, isTransfer: $0.isTransfer,
                    transferSetByUser: $0.transferSetByUser, externalIdentifier: $0.externalIdentifier,
                    dedupeKey: $0.dedupeKey ?? "", isVoice: $0.importBatchID == VoiceBatchConstants.batchID, createdAt: $0.createdAt)
            }
        }
    }

    // MARK: - Origins

    /// Accounts by name, then voice; each with the suggested bank.
    static func origins(_ rows: [Row], state: AccountState) -> [OriginSummary] {
        let counts = rows.reduce(into: [Origin: Int]()) { $0[$1.origin, default: 0] += 1 }
        var names = Set(state.banks.map { plain($0.name) })
        let matches = coincidences(rows, state: state)
        var result = counts.keys.sorted { sortKey($0) < sortKey($1) }.map { origin in
            OriginSummary(origin: origin, count: counts[origin]!, suggestion: suggestion(origin, state: state, matches: matches[origin] ?? [:], taken: &names))
        }
        // After every suggestion, so these names never change one.
        for i in result.indices {
            let origin = result[i].origin
            if case let .new(bank) = result[i].suggestion {
                result[i].newBank = bank
            } else if !state.banks.contains(where: { $0.id == bankID(origin) }) {
                result[i].newBank = newBank(origin, taken: &names)
            }
        }
        return result
    }

    private static func sortKey(_ origin: Origin) -> (Int, String, String, Int) {
        switch origin {
        case let .account(bankName, label, isCard): (0, bankName, label ?? "", isCard ? 1 : 0)
        case .voice: (1, "", "", 0)
        }
    }

    /// Per account origin and bank: rows with a movement of the same content there,
    /// each movement counted once.
    private static func coincidences(_ rows: [Row], state: AccountState) -> [Origin: [String: Int]] {
        var there: [String: [String: Int]] = [:]
        for item in state.transactions {
            there[content(item.date, item.cents, item.name), default: [:]][item.bankId, default: 0] += 1
        }
        var here: [Origin: [String: Int]] = [:]
        for row in rows where !row.isVoice {
            guard let date = row.date else { continue }
            let key = content(day(date), AccountImport.cents(row.amount), name(cp1252(row.description)))
            here[row.origin, default: [:]][key, default: 0] += 1
        }
        return here.mapValues { contents in
            contents.reduce(into: [:]) { result, entry in
                for (bank, count) in there[entry.key] ?? [:] { result[bank, default: 0] += min(count, entry.value) }
            }
        }
    }

    private static func content(_ date: String, _ cents: Int, _ name: String) -> String {
        "\(date)|\(cents)|\(plain(name))"
    }

    private static func suggestion(_ origin: Origin, state: AccountState, matches: [String: Int],
                                   taken: inout Set<String>) -> Target {
        let id = bankID(origin)
        // Created by an earlier attempt, whatever its name says now.
        if state.banks.contains(where: { $0.id == id }) { return .existing(id) }
        switch origin {
        case let .account(bankName, _, isCard):
            func score(_ bank: AccountBank) -> Int { matches[bank.id] ?? 0 }
            // The right type first: `max` keeps the first of a tie.
            let banks = state.banks.filter { ($0.type == .card) == isCard } + state.banks.filter { ($0.type == .card) != isCard }
            let named = banks.filter { plain($0.name) == plain(bankName) }.max { score($0) < score($1) }
            // Under another name on the site: one or two equal movements may be chance.
            if let top = banks.max(by: { score($0) < score($1) }), score(top) >= (named.map(score) ?? 0) + 3 {
                return .existing(top.id)
            }
            if let named { return .existing(named.id) }
        case .voice:
            let spendable = state.banks.filter { $0.type != .card }
            if let bank = spendable.first(where: \.main) ?? spendable.first { return .existing(bank.id) }
        }
        return .new(newBank(origin, taken: &taken))
    }

    private static func newBank(_ origin: Origin, taken: inout Set<String>) -> AccountBank {
        var candidates = [origin.title]
        var type = AccountBank.Kind.checking
        if case let .account(bankName, _, isCard) = origin {
            if !bankName.isEmpty { candidates.insert(bankName, at: 0) }
            if isCard { type = .card }
        }
        var names = candidates.map { AccountImport.name($0, max: 60) }
        var n = 2
        while names.allSatisfy({ taken.contains(plain($0)) }) {
            names = [AccountImport.name(origin.title, max: 55) + " \(n)"]
            n += 1
        }
        let name = names.first { !taken.contains(plain($0)) }!
        taken.insert(plain(name))
        return AccountBank(id: bankID(origin), name: name, type: type, color: "#0A84FF", initialCents: 0, main: false)
    }

    /// Derived from the origin, so every block and every attempt creates the same bank.
    static func bankID(_ origin: Origin) -> String {
        let seed = if case let .account(bankName, label, isCard) = origin { "\(bankName)\u{1F}\(label ?? "")\u{1F}\(isCard)" } else { "voice" }
        var id = String(AccountImport.sha256("finup-upload\u{1F}" + seed).prefix(32))
        for offset in [20, 16, 12, 8] { id.insert("-", at: id.index(id.startIndex, offsetBy: offset)) }
        return id
    }

    // MARK: - Plan

    /// Pure: the same rows, mapping and state give the same result. An origin
    /// missing from `mapping` (or mapped to a bank that is gone) takes the suggestion.
    /// `avoiding` are keys the server already refused.
    static func plan(_ rows: [Row], to mapping: [Origin: Target], state: AccountState, avoiding: Set<String> = []) -> Plan {
        var plan = Plan()
        var banks = Dictionary(state.banks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var targets: [Origin: AccountBank] = [:]
        let suggestions = Dictionary(uniqueKeysWithValues: origins(rows, state: state).map { ($0.origin, $0.suggestion) })
        for (origin, suggested) in suggestions {
            var target = mapping[origin] ?? suggested
            if case let .existing(id) = target, banks[id] == nil { target = suggested }
            switch target {
            case let .existing(id): targets[origin] = banks[id]
            case let .new(bank): targets[origin] = banks[bank.id] ?? bank
            }
        }

        struct Entry {
            let row: Row
            let id: String
            let date: String
            let cents: Int
            /// Cents as in the file, before "Inverter sinais".
            let original: Int
            let text: String
            let bank: AccountBank
            /// Account key without `#n`; `nil` for voice.
            let base: String?
            let key: String?
            var match: Int?
        }

        var ids = Set<String>()
        var entries: [Entry] = []
        for row in rows {
            guard let id = row.id, let date = row.date, ids.insert(id).inserted, let bank = targets[row.origin] else {
                plan.incomplete += 1
                continue
            }
            let day = day(date)
            let cents = AccountImport.cents(row.amount)
            let original = originalCents(row, date: date, saved: cents)
            let text = cp1252(row.description)
            var base: String?
            var key: String?
            if !row.isVoice {
                let found = AccountImport.baseKey(bankId: bank.id, date: day, cents: original, description: text,
                                                  externalIdentifier: row.externalIdentifier).replacingOccurrences(of: "\0", with: "")
                base = found
                key = found.hasPrefix("hash:") ? DedupeKey.occurrence(found, occurrence(row.dedupeKey)) : found
            }
            entries.append(Entry(row: row, id: id, date: day, cents: cents, original: original, text: text,
                                 bank: bank, base: base, key: key))
        }

        // Already in the account: each account movement takes at most one row, and
        // each rule runs over every row before the next one.
        let account = state.transactions
        var used = [Bool](repeating: false, count: account.count)
        func match(_ find: (Entry) -> Int?) {
            for i in entries.indices where entries[i].match == nil {
                if let j = find(entries[i]), !used[j] {
                    entries[i].match = j
                    used[j] = true
                }
            }
        }
        let byID = Dictionary(account.indices.map { (account[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        match { byID[$0.id] }
        let byKey = Dictionary(account.indices.compactMap { j in account[j].dedupeKey.map { ($0, j) } },
                               uniquingKeysWith: { first, _ in first })
        match { entry in entry.key.flatMap { byKey[$0] } }
        let byContent = Dictionary(grouping: account.indices) { content(account[$0].date, account[$0].cents, account[$0].name) }
        for sameBankOnly in [true, false] {
            match { entry in
                byContent[content(entry.date, entry.cents, name(entry.text))]?.first { j in
                    !used[j] && (account[j].bankId == entry.bank.id
                        || !sameBankOnly && (entry.row.isVoice || account[j].dedupeKey == nil))
                }
            }
        }

        var taken = Set(account.compactMap(\.dedupeKey)).union(avoiding)
        var categories: [String: String] = [:]
        var creating = Set<String>()
        for entry in entries {
            guard entry.match == nil else {
                plan.existing[entry.row.origin, default: 0] += 1
                continue
            }
            plan.added[entry.row.origin, default: 0] += 1
            var key = entry.key
            if let base = entry.base {
                // Two different movements with one key (two accounts in one bank): the next free `#n`.
                var n = 2
                while taken.contains(key!) {
                    key = "\(base)#\(n)"
                    if key!.utf16.count > 200 {
                        key = "ext:\(entry.bank.id)|sha256:\(AccountImport.sha256(entry.row.externalIdentifier ?? ""))#\(n)"
                    }
                    n += 1
                }
                taken.insert(key!)
            }
            let kind = AccountRules.spendingKind(cents: entry.cents, name: entry.text, isCard: entry.bank.type == .card)
            let cacheKey = "\(kind.rawValue)|\(entry.text)"
            let category = categories[cacheKey]
                ?? AccountRules.guessCategory(entry.text, kind: kind, categories: state.categories)
            categories[cacheKey] = category
            if banks[entry.bank.id] == nil, creating.insert(entry.bank.id).inserted {
                var bank = entry.bank
                bank.main = state.banks.isEmpty && plan.banks.isEmpty
                plan.banks.append(bank)
            }
            plan.transactions.append(AccountTransaction(
                id: entry.id, date: entry.date, name: name(entry.text), categoryId: category, bankId: entry.bank.id,
                cents: entry.cents, source: entry.row.isVoice ? .manual : .imported, isTransfer: entry.row.isTransfer,
                transferSetByUser: entry.row.transferSetByUser, dedupeKey: key))
        }
        for bank in plan.banks { banks[bank.id] = bank }

        let twins = Dictionary(uniqueKeysWithValues: entries.compactMap { e in e.match.map { (account[$0].id, e.row.isTransfer) } })
        keepMarks(&plan.transactions, state: state, newBanks: plan.banks, twins: twins)

        // Month totals: the iPhone's against what goes plus what was matched.
        var phone: [String: Totals] = [:], after: [String: Totals] = [:]
        func add(_ totals: inout [String: Totals], _ date: String, _ cents: Int, _ name: String, _ isCard: Bool, _ isTransfer: Bool) {
            guard !isTransfer else { return }
            if AccountRules.spendingKind(cents: cents, name: name, isCard: isCard) == .spending {
                totals[String(date.prefix(7)), default: Totals()].spent -= cents
            } else {
                totals[String(date.prefix(7)), default: Totals()].income += cents
            }
        }
        for row in rows {
            guard let date = row.date else { continue }
            add(&phone, day(date), AccountImport.cents(row.amount), row.description, row.isCard, row.isTransfer)
        }
        for item in plan.transactions {
            add(&plan.totals, item.date, item.cents, item.name, banks[item.bankId]?.type == .card, item.isTransfer)
        }
        after = plan.totals
        for j in entries.compactMap(\.match) {
            let item = account[j]
            add(&after, item.date, item.cents, item.name, banks[item.bankId]?.type == .card, item.isTransfer)
        }
        plan.changedMonths = Set(phone.keys).union(after.keys).sorted().compactMap {
            let (mine, theirs) = (phone[$0] ?? Totals(), after[$0] ?? Totals())
            return mine == theirs ? nil : MonthChange(month: $0, phone: mine, account: theirs)
        }
        return plan
    }

    /// The next import recomputes transfers over the whole account. Every new row
    /// whose mark it would change, or that would change the mark of a movement
    /// already there, goes as set by hand, so the totals stay as on the iPhone.
    private static func keepMarks(_ rows: inout [AccountTransaction], state: AccountState, newBanks: [AccountBank],
                                  twins: [String: Bool]) {
        var all = state
        all.banks += newBanks
        let index = Dictionary(uniqueKeysWithValues: rows.indices.map { (rows[$0].id, $0) })
        let byAmount = Dictionary(grouping: rows.indices) { abs(rows[$0].cents) }
        // Drift that exists without these rows is not theirs to fix.
        let drift = Set(AccountRules.transferChanges(state).map(\.id))
        while true {
            all.transactions = state.transactions + rows
            var lock = Set<Int>()
            for change in AccountRules.transferChanges(all) {
                if let i = index[change.id] {
                    lock.insert(i)
                } else if twins[change.id].map({ $0 != change.isTransfer }) ?? !drift.contains(change.id) {
                    for i in byAmount[abs(change.cents)] ?? [] where rows[i].source == .imported
                        && !rows[i].transferSetByUser && isNear(rows[i].date, change.date) {
                        lock.insert(i)
                    }
                }
            }
            guard !lock.isEmpty else { return }
            for i in lock { rows[i].transferSetByUser = true }
        }
    }

    /// Within two pairing windows, enough for a re-paired neighbour.
    private static func isNear(_ a: String, _ b: String) -> Bool {
        let style = Date.ISO8601FormatStyle().year().month().day()
        guard let a = try? style.parse(a), let b = try? style.parse(b) else { return false }
        return abs(a.timeIntervalSince(b)) <= Double(2 * TransferMatcher.maxDayGap) * 86_400
    }

    // MARK: - Upload-only corrections

    /// "YYYY-MM-DD"; the year 00xx an old CSV parser stored goes as 20xx.
    private static func day(_ date: Date) -> String {
        let parts = SpendingSummary.calendar.dateComponents([.year, .month, .day], from: date)
        let year = parts.year! < 100 ? parts.year! + 2000 : parts.year!
        return String(format: "%04d-%02d-%02d", year, parts.month!, parts.day!)
    }

    /// Files once read as ISO-8859-1 left C1 controls where CP1252 has "–", "€"…
    private static func cp1252(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0x80...0x9F).contains($0.value) }) else { return text }
        return text.unicodeScalars.map { scalar in
            (0x80...0x9F).contains(scalar.value)
                ? String(data: Data([UInt8(scalar.value)]), encoding: .windowsCP1252) ?? String(scalar)
                : String(scalar)
        }.joined()
    }

    /// The local key was made with the file's amount: whichever sign reproduces it.
    private static func originalCents(_ row: Row, date: Date, saved: Int) -> Int {
        let stored = row.dedupeKey.replacing(/#\d+$/, with: "")
        func matches(_ amount: Decimal) -> Bool {
            stored == DedupeKey.make(bankName: row.bankName, accountLabel: row.accountLabel, date: date, amount: amount,
                                     description: row.description, externalIdentifier: row.externalIdentifier)
        }
        return !row.isVoice && stored.hasPrefix("hash:") && !matches(row.amount) && matches(-row.amount) ? -saved : saved
    }

    private static func occurrence(_ localKey: String) -> Int {
        localKey.firstMatch(of: /#(\d+)$/).flatMap { Int($0.1) } ?? 1
    }

    /// The API refuses an empty name or a NUL, which would fail the whole block.
    private static func name(_ text: String) -> String {
        let name = AccountImport.name(text.replacingOccurrences(of: "\0", with: ""))
        return name.isEmpty ? "Sem descrição" : name
    }

    /// No accents, lowercase, single spaces.
    private static func plain(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Sending

    /// Every block of the plan; the banks go in the first.
    static func blocks(_ plan: Plan) throws -> [AccountChanges] {
        var result: [AccountChanges] = []
        var start = 0
        while start < plan.transactions.count {
            let block = try block(plan.transactions[start...], banks: start == 0 ? plan.banks : [])
            start += block.put.transactions.count
            result.append(block)
        }
        return result
    }

    /// Up to `blockSize` movements, fewer if the body would pass the API limit.
    private static func block(_ rows: ArraySlice<AccountTransaction>, banks: [AccountBank]) throws -> AccountChanges {
        var size = min(blockSize, rows.count)
        while true {
            var changes = AccountChanges()
            changes.put.banks = banks
            changes.put.transactions = Array(rows.prefix(size))
            let bytes = try changes.body().count
            if size <= 1 || bytes <= AccountImport.maxBodyBytes { return changes }
            size /= 2
        }
    }

    /// Sends block by block, planning again on the state read right before each
    /// one. Stopping midway is safe: sent rows are recognized by id.
    @MainActor
    static func send(_ rows: [Row], to mapping: [Origin: Target], account: Account,
                     progress: @escaping @MainActor (_ sent: Int, _ total: Int) -> Void = { _, _ in }) async throws -> SendResult {
        var result = SendResult()
        var accepted = Set<String>()
        var refusedKeys: [String: String] = [:]
        var given = Set<String>()
        while true {
            var block = AccountChanges()
            var pending = 0
            let skipped = try await account.commit { state in
                // Seconds with many thousands of rows: not on the main thread.
                let avoiding = Set(refusedKeys.values)
                var plan = await Task.detached(priority: .userInitiated) {
                    Self.plan(rows, to: mapping, state: state, avoiding: avoiding)
                }.value
                result.incomplete = plan.incomplete
                plan.transactions.removeAll { accepted.contains($0.id) || given.contains($0.id) }
                pending = plan.transactions.count
                if pending > 0 { block = try Self.block(plan.transactions[...], banks: plan.banks) }
                return block
            }
            guard !block.isEmpty else { break }
            let total = accepted.count + given.count + pending
            for item in block.put.transactions {
                if !skipped.contains(item.id) {
                    accepted.insert(item.id)
                } else if refusedKeys[item.id] == nil {
                    // Once more, with another key.
                    refusedKeys[item.id] = item.dedupeKey ?? ""
                } else {
                    given.insert(item.id)
                }
            }
            result.sent = accepted.count
            result.refused = given.count
            progress(accepted.count, total)
        }
        return result
    }
}
