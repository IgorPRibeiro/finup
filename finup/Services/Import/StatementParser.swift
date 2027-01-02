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
    case protectedPDF
    /// A PDF that is not a bill we know how to read.
    case unsupportedPDF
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
    /// Card bill with a printed total (PDF only).
    var bill: StatementBill? = nil
}

/// Both totals carry the app's sign (purchases negative); payments are left out.
struct StatementBill: Equatable, Sendable {
    let stated: Decimal
    let read: Decimal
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
/// Order matters for dedupe: valid UTF-8 is decoded exactly as before, so
/// descriptions (and therefore content-hash keys) of files already imported
/// do not change. Only non-UTF-8 files switch from ISO-8859-1 to CP1252,
/// which differs just in bytes 0x80–0x9F (see `DedupeKey.legacyLatin1Description`).
enum StatementText {
    static func decode(_ data: Data, declaredCharset: String? = nil) throws -> String {
        guard !data.isEmpty else { throw StatementImportError.emptyFile }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            guard let text = String(data: data, encoding: .utf16) else { throw StatementImportError.unreadableEncoding }
            guard !text.contains("\0") else { throw StatementImportError.binaryFile }
            return text.replacingOccurrences(of: "\u{FEFF}", with: "")
        }
        let bytes = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data[...]
        guard !bytes.contains(0) else { throw StatementImportError.binaryFile }
        if let text = String(data: bytes, encoding: .utf8) { return text }
        let latin1 = declaredCharset.map { $0.uppercased().contains("8859-1") } ?? false
        guard let text = (latin1 ? nil : String(data: bytes, encoding: .windowsCP1252))
            ?? String(data: bytes, encoding: .isoLatin1) else {
            throw StatementImportError.unreadableEncoding
        }
        return text
    }
}

enum StatementFileKind {
    case ofx
    case csv
    case pdf

    /// Picks a parser from a file extension (case-insensitive, leading dot optional).
    static func detect(fromFileExtension ext: String) -> StatementFileKind? {
        switch ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) {
        case "ofx", "qfx":
            return .ofx
        case "csv":
            return .csv
        case "pdf":
            return .pdf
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
        case .pdf:
            return PDFStatementParser()
        }
    }
}
