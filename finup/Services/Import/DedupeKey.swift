//
//  DedupeKey.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import Foundation
import CryptoKit

/// Computes a stable identifier used to recognize a movement that was
/// already imported, so re-running an import never creates duplicates.
enum DedupeKey {
    /// `Decimal`'s string form already round-trips exactly, and dates are
    /// normalized to a calendar day because banks do not expose the time of
    /// a posting reliably across formats (OFX vs CSV).
    static func make(
        bankName: String,
        accountLabel: String?,
        date: Date,
        amount: Decimal,
        description: String,
        externalIdentifier: String?
    ) -> String {
        let account = accountLabel ?? ""
        if let externalIdentifier, !externalIdentifier.trimmingCharacters(in: .whitespaces).isEmpty {
            return "ext:\(bankName)|\(account)|\(externalIdentifier)"
        }

        let day = DateFormatter.dedupeDay.string(from: date)
        let normalizedDescription = description
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let raw = "\(bankName)|\(account)|\(day)|\(amount)|\(normalizedDescription)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "hash:\(hex)"
    }

    /// Two identical rows in one file (e.g. two coffees, same day and price)
    /// hash the same. The 1st keeps the plain key, so rows already saved still
    /// match; the nth gets a `#n` suffix so it is not mistaken for the 1st.
    static func occurrence(_ key: String, _ n: Int) -> String {
        n > 1 ? "\(key)#\(n)" : key
    }

    /// The CSV parser used to read "05/02/25" as year 0025. Returns that
    /// date for a movement in 2000–2099 so rows stored back then still match.
    static func legacyTwoDigitYearDate(_ date: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year, (2000...2099).contains(year) else { return nil }
        components.year = year - 2000
        return calendar.date(from: components)
    }

    /// Before CP1252 support, non-UTF-8 files were decoded as ISO-8859-1,
    /// which turns bytes 0x80–0x9F (CP1252 "–", "“", "€"…) into C1 control
    /// characters. Returns the description as it was stored back then, or
    /// `nil` when it is the same, so rows imported earlier still match.
    /// Stored keys are never rewritten.
    static func legacyLatin1Description(_ description: String) -> String? {
        guard let bytes = description.data(using: .windowsCP1252),
              let legacy = String(data: bytes, encoding: .isoLatin1),
              legacy != description else { return nil }
        return legacy
    }
}

private extension DateFormatter {
    static let dedupeDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
