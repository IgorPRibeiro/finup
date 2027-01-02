//
//  ImportPreview.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import Foundation

/// The result of reading a statement file, before anything is written to the
/// local store. It is meant to be shown to the user for review/conference.
struct ImportPreview: Sendable {
    let bankName: String
    let accountLabel: String?
    /// Account declared by the file itself (OFX only), to suggest or check `accountLabel`.
    let sourceAccount: StatementAccount?
    let month: DateInterval

    /// New movements that would be saved if the import is confirmed.
    let transactionsToImport: [ParsedTransaction]
    /// Occurrence (1-based) of each `transactionsToImport` row among identical
    /// rows of the file, parallel to it; feeds the dedupe key at commit.
    /// Empty means every row is the 1st.
    var occurrences: [Int] = []
    /// Movements that match one already imported (same bank/account), either
    /// because they were already in the local store or repeated inside the
    /// file itself.
    let duplicatesSkipped: [ParsedTransaction]
    /// Movements present in the file but outside the requested month.
    let outOfRangeSkipped: [ParsedTransaction]

    /// The user flipped the sign of the whole file. The rows above keep the
    /// file's values, so the dedupe keys never depend on this.
    var inverted = false

    /// The amount that will be saved.
    func amount(of transaction: ParsedTransaction) -> Decimal {
        inverted ? -transaction.amount : transaction.amount
    }

    /// Looks at the whole file, not only the new rows.
    var signsLookInverted: Bool {
        TransferMatcher.signsLookInverted(transactionsToImport + duplicatesSkipped + outOfRangeSkipped, isCard: isCard)
    }

    var totalCredits: Decimal {
        transactionsToImport.map(amount(of:)).filter { $0 > 0 }.reduce(0, +)
    }

    var totalDebits: Decimal {
        transactionsToImport.map(amount(of:)).filter { $0 < 0 }.reduce(0, +)
    }

    var netTotal: Decimal {
        totalCredits + totalDebits
    }

    /// Optional total taken from the original statement (its footer or the
    /// bank app), used to check the import against the source of truth.
    let expectedNetTotal: Decimal?

    /// The account is a credit card.
    var isCard = false

    var bill: StatementBill?

    /// `nil` when there is nothing to compare against; `0` means the import
    /// matches the statement exactly.
    var discrepancy: Decimal? {
        guard let expectedNetTotal else { return nil }
        return netTotal - expectedNetTotal
    }

    var matchesExpectedTotal: Bool? {
        guard let discrepancy else { return nil }
        return discrepancy == 0
    }
}
