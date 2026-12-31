//
//  TransferMatcher.swift
//  finup
//

import Foundation

/// Finds movements that are not real income/spending: transfers between own
/// accounts and card-bill payments (and tells refunds apart). Pure, so it is
/// testable without Core Data.
enum TransferMatcher {
    struct Candidate<ID: Hashable> {
        let id: ID
        /// Calendar day at UTC midnight.
        let date: Date
        let amount: Decimal
        /// Bank + account; a pair needs two different sources.
        let source: String
        let description: String
        /// The account is a credit card.
        let isCard: Bool
    }

    static let maxDayGap = 2

    // All patterns are matched against `normalized(_:)` text (no DE/DA/DO).

    /// Account debit that means "paid the card bill".
    static let billPaymentPatterns = ["PAGTO FATURA", "PGTO FATURA", "PAGAMENTO FATURA", "PAG FATURA",
                                      "PAGTO CARTAO", "PGTO CARTAO", "PAGAMENTO CARTAO", "PAG CARTAO", "FATURA CARTAO"]
    /// Card credit that means "the bill was paid" (besides the ones above).
    static let cardPaymentPatterns = ["PAGAMENTO RECEBIDO", "PAGAMENTO EFETUADO", "PAGTO", "PGTO"]
    static let refundPatterns = ["ESTORNO", "REEMBOLSO", "DEVOLUCAO"]

    /// ids to mark as transfer. Pairs (same absolute value, opposite signs,
    /// different sources, <= 2 days apart; one pair per movement) come first;
    /// a lone bill-payment debit (account) or payment credit (card) is then
    /// marked even without a counterpart. Card purchases and movements described
    /// as refunds never match; any other card credit can pair.
    /// ponytail: greedy nearest-date matching; ambiguous triples may pair the
    /// "wrong" two, fixable by the manual toggle.
    static func transferIDs<ID: Hashable>(_ candidates: [Candidate<ID>]) -> Set<ID> {
        let sorted = candidates
            .filter { !($0.isCard && $0.amount < 0) && !($0.amount > 0 && hasRefundWord($0.description)) }
            .sorted { $0.date < $1.date }
        var marked = Set<ID>()
        for (i, a) in sorted.enumerated() where !marked.contains(a.id) {
            // Sorted by date: stop at the window instead of scanning everything after it.
            let match = sorted[(i + 1)...]
                .prefix { $0.date.timeIntervalSince(a.date) <= Double(maxDayGap) * 86_400 }
                .first { b in
                    !marked.contains(b.id) && b.amount == -a.amount && a.amount != 0 && b.source != a.source
                }
            if let match { marked.insert(a.id); marked.insert(match.id) }
        }
        for c in sorted where c.isCard ? c.amount > 0 && isCardPayment(c.description) : c.amount < 0 && isBillPayment(c.description) {
            marked.insert(c.id)
        }
        return marked
    }

    static func isBillPayment(_ description: String) -> Bool {
        let text = normalized(description)
        return !text.contains("CARTAO DEBITO") && billPaymentPatterns.contains { text.contains($0) }
    }

    /// Money coming back: reduces spending instead of counting as income. On a
    /// card every credit that is not a bill payment is one.
    static func isRefund(amount: Decimal, description: String, isCard: Bool) -> Bool {
        guard amount > 0 else { return false }
        return hasRefundWord(description) || (isCard && !isCardPayment(description))
    }

    private static func hasRefundWord(_ description: String) -> Bool {
        let text = normalized(description)
        return refundPatterns.contains { text.contains($0) }
    }

    /// Card exports often bring purchases as positive values: true when most
    /// purchases are. Payments and refunds named as such, and zeros, do not
    /// count. Only used to warn; inverting is always the user's choice (#45).
    static func signsLookInverted(_ transactions: [ParsedTransaction], isCard: Bool) -> Bool {
        guard isCard else { return false }
        let purchases = transactions.filter {
            $0.amount != 0 && !isCardPayment($0.description) && !hasRefundWord($0.description)
        }
        return purchases.filter { $0.amount > 0 }.count * 2 > purchases.count
    }

    /// "Estorno pagamento ..." is a refund, not a payment.
    private static func isCardPayment(_ description: String) -> Bool {
        guard !hasRefundWord(description) else { return false }
        let text = normalized(description)
        return isBillPayment(description) || cardPaymentPatterns.contains { text.contains($0) }
    }

    /// No accents, uppercase, punctuation as single spaces, without DE/DA/DO.
    private static func normalized(_ description: String) -> String {
        description.folding(options: .diacriticInsensitive, locale: nil).uppercased()
            .split { !$0.isLetter && !$0.isNumber }
            .filter { !["DE", "DA", "DO"].contains($0) }
            .joined(separator: " ")
    }
}
