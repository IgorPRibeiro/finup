//
//  TransferMatcher.swift
//  finup
//

import Foundation

/// Finds movements that are not real income/spending: transfers between own
/// accounts and card-bill payments. Pure, so it is testable without Core Data.
enum TransferMatcher {
    struct Candidate<ID: Hashable> {
        let id: ID
        /// Calendar day at UTC midnight.
        let date: Date
        let amount: Decimal
        /// Bank + account; a pair needs two different sources.
        let source: String
        let description: String
    }

    static let maxDayGap = 2

    /// Debit descriptions that mean "paid the card bill" (compared without
    /// accents, case-insensitively).
    static let billPaymentPatterns = ["PAGTO FATURA", "PAGAMENTO FATURA", "PAGAMENTO CARTAO", "PAG FATURA"]

    /// ids to mark as transfer. Pairs (same absolute value, opposite signs,
    /// different sources, <= 2 days apart; one pair per movement) come first;
    /// a lone bill-payment debit is then marked even without a counterpart.
    /// ponytail: greedy nearest-date matching; ambiguous triples may pair the
    /// "wrong" two, fixable by the manual toggle.
    static func transferIDs<ID: Hashable>(_ candidates: [Candidate<ID>]) -> Set<ID> {
        let sorted = candidates.sorted { $0.date < $1.date }
        var marked = Set<ID>()
        for (i, a) in sorted.enumerated() where !marked.contains(a.id) {
            let match = sorted[(i + 1)...].first { b in
                !marked.contains(b.id) && b.amount == -a.amount && a.amount != 0 && b.source != a.source
                    && b.date.timeIntervalSince(a.date) <= Double(maxDayGap) * 86_400
            }
            if let match { marked.insert(a.id); marked.insert(match.id) }
        }
        for c in candidates where c.amount < 0 && isBillPayment(c.description) { marked.insert(c.id) }
        return marked
    }

    static func isBillPayment(_ description: String) -> Bool {
        let text = description.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased()
        return billPaymentPatterns.contains { text.contains($0) }
    }
}
