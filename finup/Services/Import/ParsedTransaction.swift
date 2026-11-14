//
//  ParsedTransaction.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import Foundation

/// A single movement read from a bank statement file, before it is checked
/// for duplicates or saved to the local store.
struct ParsedTransaction: Equatable, Sendable {
    let date: Date
    /// Positive for credits, negative for debits.
    let amount: Decimal
    let description: String
    /// Identifier the bank itself assigns to the movement (OFX FITID, for
    /// example). When present it is the most reliable way to detect repeats.
    let externalIdentifier: String?
    /// The original line(s) the value was parsed from, kept for audit/review.
    let rawLine: String
}
