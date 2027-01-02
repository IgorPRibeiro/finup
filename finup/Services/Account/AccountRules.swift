//
//  AccountRules.swift
//  finup
//
//  Pure ports of the site's rules (changes.ts, quickEntry.ts, transfers.ts):
//  the same data must come out the same on both.
//

import Foundation

extension AccountBank: Identifiable {}
extension AccountCategory: Identifiable {}
extension AccountTransaction: Identifiable {}

extension AccountState {
    /// The state after `changes` (`apply` + `withoutSkipped` on the site):
    /// replaced items keep their place, new ones go last.
    func applying(_ changes: AccountChanges, skipping skipped: Set<String> = []) -> AccountState {
        AccountState(
            banks: Self.merge(banks, put: changes.put.banks, delete: changes.delete.banks),
            categories: Self.merge(categories, put: changes.put.categories, delete: changes.delete.categories),
            transactions: Self.merge(transactions, put: changes.put.transactions.filter { !skipped.contains($0.id) },
                                     delete: changes.delete.transactions),
            settings: changes.settings ?? settings,
            shopping: Self.merge(shopping, put: changes.put.shopping, delete: changes.delete.shopping))
    }

    private static func merge<Item: Identifiable>(_ list: [Item], put: [Item], delete: [String]) -> [Item] where Item.ID == String {
        var pending = Dictionary(put.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let gone = Set(delete)
        var result = list.filter { !gone.contains($0.id) }.map { pending.removeValue(forKey: $0.id) ?? $0 }
        for item in put {
            if let new = pending.removeValue(forKey: item.id) { result.append(new) }
        }
        return result
    }

    /// The bank a form starts with: the main one, else the first.
    var defaultBankID: String? { (banks.first(where: \.main) ?? banks.first)?.id }

    var cardBankIDs: Set<String> { Set(banks.filter { $0.type == .card }.map(\.id)) }
}

enum AccountRules {
    // JavaScript's `\b` and `\d` are ASCII only; ICU's are not, hence the lookarounds.
    private static let start = "(?<![A-Za-z0-9_])"
    private static let end = "(?![A-Za-z0-9_])"

    /// Same order and expressions as `RULES` on the site, matched without accents.
    private static let categoryRules: [(id: String, regex: NSRegularExpression)] = [
        ("transp", "\(start)uber(trip)?\(end)|(?<![0-9.,])99(?![0-9]|[.,][0-9])|\(start)taxi\(end)|\(start)onibus\(end)|\(start)gasolina\(end)|\(start)posto\(end)|\(start)metro\(end)"),
        ("alim", "mercado|padaria|restaurante|lanche|ifood|almoco|jantar|\(start)cafe(s|teria)?\(end)"),
        ("saude", "farmacia|\(start)medic(o|a|os|as|amentos?)?\(end)|drogaria"),
        ("moradia", "aluguel|condom"),
        ("contas", "\(start)luz\(end)|\(start)agua\(end)|internet|energia|telefone"),
        ("lazer", "cinema|\(start)shows?\(end)|streaming|\(start)bar\(end)"),
        ("salario", "salario"),
        ("freela", "freela|projeto"),
        ("compras", "\(start)compr(?!ovante)|\(start)lojas?\(end)"),
    ].map { ($0.0, try! NSRegularExpression(pattern: $0.1)) }

    /// Suggested category id for a description (`guess` on the site); `outros` when nothing fits.
    static func guessCategory(_ text: String, kind: AccountCategory.Kind, categories: [AccountCategory]) -> String {
        let marks: Set<Unicode.GeneralCategory> = [.nonspacingMark, .spacingMark, .enclosingMark]
        let scalars = text.decomposedStringWithCanonicalMapping.unicodeScalars
            .filter { !marks.contains($0.properties.generalCategory) }
        let plain = String(String.UnicodeScalarView(scalars)).lowercased()
        let range = NSRange(plain.startIndex..., in: plain)
        return categoryRules.first { rule in
            rule.regex.firstMatch(in: plain, range: range) != nil
                && categories.contains { $0.id == rule.id && ($0.kind == kind || $0.kind == .both) }
        }?.id ?? "outros"
    }

    /// Spending when money leaves or comes back as a refund; income otherwise.
    static func spendingKind(cents: Int, name: String, isCard: Bool) -> AccountCategory.Kind {
        cents < 0 || TransferMatcher.isRefund(amount: Decimal(cents), description: name, isCard: isCard) ? .spending : .income
    }

    /// Only the movements whose mark changes, already with the new `isTransfer`.
    /// Manual and hand-marked ones are left alone.
    static func transferChanges(_ state: AccountState) -> [AccountTransaction] {
        let cards = state.cardBankIDs
        let automatic = state.transactions.filter { $0.source == .imported && !$0.transferSetByUser }
        let ids = TransferMatcher.transferIDs(automatic.compactMap { item in
            (try? Date(item.date, strategy: .iso8601.year().month().day())).map {
                TransferMatcher.Candidate(id: item.id, date: $0, amount: Decimal(item.cents), source: item.bankId,
                                          description: item.name, isCard: cards.contains(item.bankId))
            }
        })
        return automatic.filter { $0.isTransfer != ids.contains($0.id) }.map {
            var item = $0
            item.isTransfer.toggle()
            return item
        }
    }
}
