//
//  OFXStatementParser.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import Foundation

/// Parses the `<STMTTRN>` blocks of an OFX/QFX bank statement.
///
/// OFX is SGML, not XML: tags are frequently left unclosed (`<DTPOSTED>` has
/// no matching `</DTPOSTED>`), so this parser reads each transaction block as
/// text and pulls tag values by plain string search instead of relying on an
/// XML parser.
struct OFXStatementParser: StatementParser {
    func parse(data: Data) throws -> ParsedStatement {
        let decoded = try StatementText.decode(data, declaredCharset: Self.declaredCharset(in: data))
        let text = decoded.text
        guard !StatementText.trimmed(text).isEmpty else {
            throw StatementImportError.emptyFile
        }

        // CURDEF is the statement default and CURRENCY/CURSYM a movement whose
        // TRNAMT is in another currency. ORIGCURRENCY only records the original
        // currency of an amount already converted to BRL, so it is allowed.
        let checked = Self.removingAggregates("ORIGCURRENCY", from: text)
        for currency in Self.values(for: "CURDEF", in: checked) + Self.values(for: "CURSYM", in: checked)
        where currency.uppercased() != "BRL" {
            throw StatementImportError.unsupportedCurrency(String(currency.uppercased().prefix(3)))
        }
        let account = try Self.account(in: text)

        let normalizedText = text.replacingOccurrences(of: "<STMTTRN>", with: "<STMTTRN>", options: .caseInsensitive)
        let blocks = normalizedText.components(separatedBy: "<STMTTRN>").dropFirst()
        guard !blocks.isEmpty else {
            throw StatementImportError.invalidRow(line: 1, field: .missingTag)
        }
        guard blocks.count <= StatementLimits.maxTransactions else {
            throw StatementImportError.tooManyTransactions(max: StatementLimits.maxTransactions)
        }

        var transactions: [ParsedTransaction] = []
        for (offset, block) in blocks.enumerated() {
            let line = offset + 1
            let body = block.range(of: "</STMTTRN>", options: .caseInsensitive).map { String(block[..<$0.lowerBound]) } ?? block

            guard let dateRaw = Self.value(for: "DTPOSTED", in: body),
                  let amountRaw = Self.value(for: "TRNAMT", in: body) else {
                throw StatementImportError.invalidRow(line: line, field: .missingTag)
            }
            guard let date = Self.parseDate(dateRaw) else {
                throw StatementImportError.invalidRow(line: line, field: .date)
            }
            guard StatementLimits.isPlausible(date) else {
                throw StatementImportError.dateOutOfRange(line: line)
            }
            guard let amount = StatementLimits.amount(from: amountRaw.replacingOccurrences(of: ",", with: ".")) else {
                throw StatementImportError.invalidRow(line: line, field: .amount)
            }

            func fields(previous: StatementText? = nil) -> ParsedTransaction.Fields {
                func read(_ tag: String) -> String? {
                    Self.values(for: tag, in: body, limit: 1, previous: previous).first
                }
                let description = [read("NAME"), read("MEMO")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " - ")
                return ParsedTransaction.Fields(description, read("FITID"))
            }
            transactions.append(ParsedTransaction(date: date, amount: amount, current: fields(), previous: fields(previous: decoded),
                                                  rawLine: "<STMTTRN>\(body)</STMTTRN>"))
        }
        return ParsedStatement(transactions: transactions, account: account)
    }

    /// One account per file: a statement mixing accounts would merge their
    /// movements under the single bank/account the user picked.
    /// Only `BANKACCTFROM`/`CCACCTFROM` identify the statement's account;
    /// `BANKACCTTO`/`CCACCTTO` inside a transfer are the other side. An
    /// unclosed aggregate (invalid OFX) yields no account and no multi-account check.
    private static func account(in text: String) throws -> StatementAccount? {
        let accounts = [("BANKACCTFROM", false), ("CCACCTFROM", true)].flatMap { tag, isCard in
            aggregates(tag, in: text).compactMap { block in
                value(for: "ACCTID", in: block).map {
                    StatementAccount(bankID: value(for: "BANKID", in: block), branchID: value(for: "BRANCHID", in: block), accountID: $0, isCard: isCard)
                }
            }
        }
        guard Set(accounts.map { [$0.bankID ?? "", $0.accountID] }).count <= 1 else {
            throw StatementImportError.multipleAccounts
        }
        return accounts.first
    }

    /// Contents of each `<TAG>…</TAG>` aggregate (aggregates are closed in OFX).
    private static func aggregates(_ tag: String, in text: String) -> [String] {
        var results: [String] = []
        var searchStart = text.startIndex
        while let open = text.range(of: "<\(tag)>", options: .caseInsensitive, range: searchStart..<text.endIndex),
              let close = text.range(of: "</\(tag)>", options: .caseInsensitive, range: open.upperBound..<text.endIndex) {
            results.append(String(text[open.upperBound..<close.lowerBound]))
            searchStart = close.upperBound
        }
        return results
    }

    /// One pass: keeps the text outside every closed `<TAG>…</TAG>`.
    private static func removingAggregates(_ tag: String, from text: String) -> String {
        var result = ""
        var searchStart = text.startIndex
        while let open = text.range(of: "<\(tag)>", options: .caseInsensitive, range: searchStart..<text.endIndex),
              let close = text.range(of: "</\(tag)>", options: .caseInsensitive, range: open.upperBound..<text.endIndex) {
            result += text[searchStart..<open.lowerBound]
            searchStart = close.upperBound
        }
        return result + text[searchStart...]
    }

    /// `CHARSET:1252` / `ENCODING:UTF-8` from the SGML header (plain ASCII, before `<OFX>`).
    private static func declaredCharset(in data: Data) -> String? {
        let head = String(decoding: data.prefix(1024), as: UTF8.self)
        let line = head.split(whereSeparator: \.isNewline).first { $0.uppercased().hasPrefix("CHARSET:") }
        return line.map { String($0.dropFirst("CHARSET:".count)).trimmingCharacters(in: .whitespaces) }
    }

    private static func value(for tag: String, in block: String) -> String? {
        values(for: tag, in: block, limit: 1).first
    }

    /// Text after each `<TAG>` up to the next `<` or line break, trimmed.
    private static func values(for tag: String, in text: String, limit: Int = .max, previous: StatementText? = nil) -> [String] {
        // A combining mark can share a Character with the closing ">".
        // The old, nonliteral search missed the tag, which also affected its key.
        let options: String.CompareOptions = previous == nil ? [.caseInsensitive, .literal] : .caseInsensitive
        var results: [String] = []
        var searchStart = text.startIndex
        while results.count < limit,
              let match = text.range(of: "<\(tag)>", options: options, range: searchStart..<text.endIndex) {
            let value = text.unicodeScalars[match.upperBound...].prefix { $0 != "<" && $0 != "\r" && $0 != "\n" }
            if let previous {
                results.append(previous.previousText(String(value)).trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                results.append(StatementText.trimmed(String(value)))
            }
            searchStart = value.endIndex
        }
        return results
    }

    private static let dayFormatter: DateFormatter = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.isLenient = false
        formatter.dateFormat = "yyyyMMdd"
        return formatter
    }()

    private static func parseDate(_ raw: String) -> Date? {
        // DTPOSTED looks like "20250203120000[-3:BRT]" or just "20250203".
        let digits = raw.prefix(while: { $0.isNumber })
        guard digits.count >= 8 else { return nil }
        return dayFormatter.date(from: String(digits.prefix(8)))
    }
}
