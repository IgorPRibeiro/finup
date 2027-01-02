//
//  StatementParser.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import Foundation

/// Everything that can go wrong while reading a statement. Cases never carry
/// file contents (only line numbers or ISO codes), so they are safe to show
/// and to log.
enum StatementImportError: Error, Equatable {
    enum Field: Equatable, Sendable { case date, amount, quotes, columnCount, missingTag }

    case unsupportedFormat
    case fileTooLarge(maxBytes: Int)
    case tooManyTransactions(max: Int)
    case emptyFile
    case unreadableEncoding
    /// NUL bytes: a binary or corrupted file, not a text statement.
    case binaryFile
    case missingColumns
    /// CSV: line in the file; OFX: 1-based index of the `<STMTTRN>` block.
    case invalidRow(line: Int, field: Field)
    case dateOutOfRange(line: Int)
    case unsupportedCurrency(String)
    case multipleAccounts
    case noMonth
    /// The local store is not open (see `PersistenceController.loadError`).
    case storeUnavailable
    /// There is an account, but no reading of it (device locked, or never loaded).
    case accountUnavailable
}

/// Account a statement belongs to, when the file says so (OFX `BANKACCTFROM`/`CCACCTFROM`).
struct StatementAccount: Equatable, Sendable {
    let bankID: String?
    let branchID: String?
    let accountID: String
    /// Credit card (`CCACCTFROM`).
    var isCard = false
}

struct ParsedStatement: Sendable {
    let transactions: [ParsedTransaction]
    let account: StatementAccount?
}

/// Turns the raw bytes of a bank statement file into `ParsedTransaction`
/// values. Implementations never touch Core Data or the file system; they
/// only transform data already in memory, which keeps them easy to test.
protocol StatementParser: Sendable {
    func parse(data: Data) throws -> ParsedStatement
}

/// Sanity bounds shared by every parser and by the importer.
enum StatementLimits {
    static let maxFileBytes = 10 * 1024 * 1024
    static let maxTransactions = 50_000

    private static let earliestDate = Date(timeIntervalSince1970: 946_684_800) // 2000-01-01 UTC

    /// Rejects typos and two-digit-year accidents (e.g. year 0025).
    static func isPlausible(_ date: Date, now: Date = Date()) -> Bool {
        date >= earliestDate && date <= now.addingTimeInterval(366 * 86_400)
    }

    /// Up to 13 integer digits and at most 2 decimals, dot as separator.
    static func amount(from normalized: String) -> Decimal? {
        guard normalized.wholeMatch(of: #/[+-]?[0-9]{1,13}(\.[0-9]{1,2})?/#) != nil else { return nil }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US"))
    }
}

/// Bytes → text for statement files.
///
/// Foundation rejects five unassigned bytes in Windows-1252. The web
/// decoder keeps those controls and still maps the other bytes in the file.
struct StatementText {
    let text: String
    private var wasLatin1 = false
    // Bytes 0x80–0x9F, in order. All other bytes agree with ISO-8859-1.
    private static let cp1252 = Array("€\u{81}‚ƒ„…†‡ˆ‰Š‹Œ\u{8D}Ž\u{8F}\u{90}‘’“”•–—˜™š›œ\u{9D}žŸ".unicodeScalars)

    static func decode(_ data: Data, declaredCharset: String? = nil) throws -> StatementText {
        guard !data.isEmpty else { throw StatementImportError.emptyFile }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            guard let text = String(data: data, encoding: .utf16) else { throw StatementImportError.unreadableEncoding }
            guard !text.contains("\0") else { throw StatementImportError.binaryFile }
            return Self(text: text.replacingOccurrences(of: "\u{FEFF}", with: ""))
        }
        let bytes = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data[...]
        guard !bytes.contains(0) else { throw StatementImportError.binaryFile }
        if let text = String(data: bytes, encoding: .utf8) { return Self(text: text) }
        let latin1 = declaredCharset.map { $0.uppercased().contains("8859-1") } ?? false
        if let text = String(data: bytes, encoding: latin1 ? .isoLatin1 : .windowsCP1252) {
            return Self(text: text)
        }
        var text = ""
        text.reserveCapacity(bytes.count)
        for byte in bytes {
            text.unicodeScalars.append((0x80...0x9F).contains(byte) ? cp1252[Int(byte) - 0x80] : Unicode.Scalar(byte))
        }
        return Self(text: text, wasLatin1: true)
    }

    /// On a fallback file the old parser read every field as Latin-1,
    /// including identifiers and rows without an unassigned byte.
    func previousText(_ value: String) -> String {
        guard wasLatin1 else { return value }
        var result = ""
        for scalar in value.unicodeScalars {
            if let index = Self.cp1252.firstIndex(of: scalar) {
                result.unicodeScalars.append(Unicode.Scalar(UInt8(0x80 + index)))
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// ECMAScript String.trim includes the BOM but excludes NEL and U+200B.
    static func trimmed(_ text: String) -> String {
        func keep(_ scalar: Unicode.Scalar) -> Bool {
            scalar == "\u{85}" || (!scalar.properties.isWhitespace && scalar != "\u{FEFF}")
        }
        let scalars = text.unicodeScalars
        guard let start = scalars.firstIndex(where: keep), let end = scalars.lastIndex(where: keep) else { return "" }
        return String(scalars[start...end])
    }
}

enum StatementFileKind {
    case ofx
    case csv

    /// Picks a parser from a file extension (case-insensitive, leading dot optional).
    static func detect(fromFileExtension ext: String) -> StatementFileKind? {
        switch ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) {
        case "ofx", "qfx":
            return .ofx
        case "csv":
            return .csv
        default:
            return nil
        }
    }

    func makeParser() -> StatementParser {
        switch self {
        case .ofx:
            return OFXStatementParser()
        case .csv:
            return CSVStatementParser()
        }
    }
}
