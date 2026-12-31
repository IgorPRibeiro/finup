//
//  AccountImport.swift
//  finup
//
//  Port of web/src/lib/import/index.ts: the same file imported here and on the
//  site gives the same `dedupeKey`s. The Core Data key (`DedupeKey`) is another one.
//

import CryptoKit
import Foundation

enum AccountImport {
    static let maxTransactions = 5_000 // API limit per call
    static let maxBodyBytes = 2 * 1024 * 1024

    /// The new movements, for review, and how many the account already had.
    /// Takes the WHOLE file; `inverted` flips the saved sign, never the key.
    static func plan(_ state: AccountState, bankId: String, transactions: [ParsedTransaction],
                     inverted: Bool = false) -> (rows: [AccountTransaction], duplicates: Int) {
        var taken = Set(state.transactions.compactMap(\.dedupeKey))
        let isCard = state.cardBankIDs.contains(bankId)
        var occurrences: [String: Int] = [:]
        var rows: [AccountTransaction] = []
        for parsed in transactions {
            let original = cents(parsed.amount)
            let date = parsed.date.formatted(.iso8601.year().month().day())
            let key = dedupeKey(bankId: bankId, date: date, cents: original, parsed: parsed, occurrences: &occurrences)
            guard taken.insert(key).inserted else { continue }
            let value = inverted ? -original : original
            let kind = AccountRules.spendingKind(cents: value, name: parsed.description, isCard: isCard)
            rows.append(AccountTransaction(
                id: UUID().uuidString.lowercased(), date: date, name: name(parsed.description),
                categoryId: AccountRules.guessCategory(parsed.description, kind: kind, categories: state.categories),
                bankId: bankId, cents: value, source: .imported, isTransfer: false, transferSetByUser: false,
                dedupeKey: key))
        }
        return (rows, transactions.count - rows.count)
    }

    /// The single write of an import: the reviewed rows already marked as
    /// transfers, plus the older movements whose mark changed.
    static func importChanges(_ state: AccountState, rows: [AccountTransaction]) throws -> AccountChanges {
        var changes = AccountChanges()
        guard !rows.isEmpty else { return changes }
        var all = state
        all.transactions += rows
        let marked = AccountRules.transferChanges(all)
        let byID = Dictionary(marked.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let new = Set(rows.map(\.id))
        changes.put.transactions = rows.map { byID[$0.id] ?? $0 } + marked.filter { !new.contains($0.id) }
        guard changes.put.transactions.count <= maxTransactions, try changes.body().count <= maxBodyBytes else {
            throw StatementImportError.tooManyTransactions(max: maxTransactions)
        }
        return changes
    }

    /// The parsers only accept two decimals, so the rounding changes nothing for them.
    static func cents(_ amount: Decimal) -> Int {
        var value = amount * 100, whole = Decimal()
        NSDecimalRound(&whole, &value, 0, .plain)
        return Int("\(whole)")!
    }

    /// Cut at 200 UTF-16 units, as `slice(0, 200).toWellFormed()`: a split pair becomes U+FFFD.
    static func name(_ description: String, max: Int = 200) -> String {
        String(decoding: description.utf16.prefix(max), as: UTF16.self)
    }

    /// `occurrences` counts identical rows without an ID within the file.
    private static func dedupeKey(bankId: String, date: String, cents: Int, parsed: ParsedTransaction,
                                  occurrences: inout [String: Int]) -> String {
        let key = baseKey(bankId: bankId, date: date, cents: cents, description: parsed.description,
                          externalIdentifier: parsed.externalIdentifier)
        guard key.hasPrefix("hash:") else { return key }
        occurrences[key, default: 0] += 1
        return DedupeKey.occurrence(key, occurrences[key, default: 1])
    }

    /// The key before the `#n` of repeated rows: `ext:` with a bank ID, else `hash:`.
    static func baseKey(bankId: String, date: String, cents: Int, description: String, externalIdentifier: String?) -> String {
        if let external = externalIdentifier, !trimmed(external).isEmpty {
            let key = "ext:\(bankId)|\(external)"
            return key.utf16.count <= 200 ? key : "ext:\(bankId)|sha256:\(sha256(external))"
        }
        return "hash:" + sha256("\(bankId)|\(date)|\(cents)|\(trimmed(description).lowercased(with: Locale(identifier: "en_US")))")
    }

    /// JavaScript's `trim()`: its set differs from Foundation's (U+0085, U+FEFF, U+200B).
    private static func trimmed(_ text: String) -> String {
        func isSpace(_ scalar: Unicode.Scalar) -> Bool {
            scalar == "\u{FEFF}" || (scalar.properties.isWhitespace && scalar != "\u{85}")
        }
        let scalars = text.unicodeScalars.drop(while: isSpace).reversed().drop(while: isSpace).reversed()
        return String(String.UnicodeScalarView(scalars))
    }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
