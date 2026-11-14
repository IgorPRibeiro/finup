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
/// text and pulls tag values with a small regular expression instead of
/// relying on an XML parser.
struct OFXStatementParser: StatementParser {
    func parse(data: Data) throws -> [ParsedTransaction] {
        guard let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1) else {
            throw StatementParsingError.unreadableEncoding
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw StatementParsingError.emptyFile
        }

        if let currency = Self.value(for: "CURDEF", in: text), currency.uppercased() != "BRL" {
            throw StatementParsingError.malformedRow("Moeda não suportada: \(currency). Importe um extrato em BRL.")
        }
        let openingTag = try NSRegularExpression(pattern: "<STMTTRN>", options: .caseInsensitive)
        let normalizedText = openingTag.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "<STMTTRN>")
        let blocks = normalizedText.components(separatedBy: "<STMTTRN>").dropFirst()
        guard !blocks.isEmpty else {
            throw StatementParsingError.malformedRow("Nenhum <STMTTRN> encontrado no arquivo OFX.")
        }

        var transactions: [ParsedTransaction] = []
        for block in blocks {
            let body = block.range(of: "</STMTTRN>", options: .caseInsensitive).map { String(block[..<$0.lowerBound]) } ?? block

            guard let dateRaw = Self.value(for: "DTPOSTED", in: body) else {
                throw StatementParsingError.malformedRow("DTPOSTED ausente em um lançamento OFX.")
            }
            guard let amountRaw = Self.value(for: "TRNAMT", in: body) else {
                throw StatementParsingError.malformedRow("TRNAMT ausente em um lançamento OFX.")
            }
            guard let date = Self.parseDate(dateRaw) else {
                throw StatementParsingError.malformedRow("Data inválida no OFX: \(dateRaw)")
            }
            let normalizedAmount = amountRaw.replacingOccurrences(of: ",", with: ".")
            guard normalizedAmount.range(of: "^[+-]?[0-9]+(\\.[0-9]{1,2})?$", options: .regularExpression) != nil,
                  let amount = Decimal(string: normalizedAmount, locale: Locale(identifier: "en_US")) else {
                throw StatementParsingError.malformedRow("Valor inválido no OFX: \(amountRaw)")
            }

            let name = Self.value(for: "NAME", in: body)
            let memo = Self.value(for: "MEMO", in: body)
            let description = [name, memo]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " - ")
            let fitID = Self.value(for: "FITID", in: body)

            transactions.append(
                ParsedTransaction(
                    date: date,
                    amount: amount,
                    description: description.isEmpty ? "Lançamento sem descrição" : description,
                    externalIdentifier: fitID,
                    rawLine: "<STMTTRN>\(body)</STMTTRN>"
                )
            )
        }
        return transactions
    }

    private static func value(for tag: String, in block: String) -> String? {
        let pattern = "<\(tag)>([^<\\r\\n]*)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(block.startIndex..<block.endIndex, in: block)
        guard let match = regex.firstMatch(in: block, options: [], range: range),
              let valueRange = Range(match.range(at: 1), in: block) else {
            return nil
        }
        return String(block[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseDate(_ raw: String) -> Date? {
        // DTPOSTED looks like "20250203120000[-3:BRT]" or just "20250203".
        let digits = raw.prefix(while: { $0.isNumber })
        guard digits.count >= 8 else { return nil }
        let yyyyMMdd = String(digits.prefix(8))

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.isLenient = false
            formatter.dateFormat = "yyyyMMdd"
        return formatter.date(from: yyyyMMdd)
    }
}
