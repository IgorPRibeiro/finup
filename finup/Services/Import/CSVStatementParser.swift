//
//  CSVStatementParser.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import Foundation

/// Parses a generic CSV bank export.
///
/// Many Brazilian banks export CSV with their own header names and with a
/// comma used as decimal separator instead of a delimiter, so this parser
/// looks the header up by common column aliases and auto-detects the number
/// format, rather than assuming one fixed layout.
struct CSVStatementParser: StatementParser {
    private static let dateColumnAliases = ["data", "date", "data lancamento", "data da transacao"]
    private static let descriptionColumnAliases = ["descricao", "description", "historico", "lancamento", "memo", "title"]
    private static let amountColumnAliases = ["valor", "amount", "value", "valor (r$)"]
    private static let idColumnAliases = ["id", "identificador", "fitid"]

    func parse(data: Data) throws -> ParsedStatement {
        let text = try StatementText.decode(data).replacingOccurrences(of: "\u{FEFF}", with: "")
        let headerLine = text.split(whereSeparator: { $0.isNewline }).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let delimiter: Character = headerLine?.contains(";") == true ? ";" : ","
        let rows = try Self.rows(in: text, delimiter: delimiter)
        guard let headerRow = rows.first else {
            throw StatementImportError.emptyFile
        }

        let header = headerRow.fields.map {
            $0.trimmingCharacters(in: .whitespaces).folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR")).lowercased()
        }
        guard let dateIndex = Self.index(of: Self.dateColumnAliases, in: header),
              let descriptionIndex = Self.index(of: Self.descriptionColumnAliases, in: header),
              let amountIndex = Self.index(of: Self.amountColumnAliases, in: header) else {
            throw StatementImportError.missingColumns
        }
        let idIndex = Self.index(of: Self.idColumnAliases, in: header)
        let maxIndex = [dateIndex, descriptionIndex, amountIndex, idIndex].compactMap { $0 }.max() ?? 0
        guard rows.count - 1 <= StatementLimits.maxTransactions else {
            throw StatementImportError.tooManyTransactions(max: StatementLimits.maxTransactions)
        }

        var transactions: [ParsedTransaction] = []
        for row in rows.dropFirst() {
            let columns = row.fields.map { $0.trimmingCharacters(in: .whitespaces) }
            guard columns.count > maxIndex else {
                throw StatementImportError.invalidRow(line: row.line, field: .columnCount)
            }
            guard let date = Self.parseDate(columns[dateIndex]) else {
                throw StatementImportError.invalidRow(line: row.line, field: .date)
            }
            guard StatementLimits.isPlausible(date) else {
                throw StatementImportError.dateOutOfRange(line: row.line)
            }
            guard let amount = Self.parseAmount(columns[amountIndex]) else {
                throw StatementImportError.invalidRow(line: row.line, field: .amount)
            }

            let description = columns[descriptionIndex]
            let externalIdentifier = idIndex.map { columns[$0] }.flatMap { $0.isEmpty ? nil : $0 }
            transactions.append(
                ParsedTransaction(
                    date: date,
                    amount: amount,
                    description: description.isEmpty ? "Lançamento sem descrição" : description,
                    externalIdentifier: externalIdentifier,
                    rawLine: row.raw
                )
            )
        }
        return ParsedStatement(transactions: transactions, account: nil)
    }

    private static func index(of aliases: [String], in header: [String]) -> Int? {
        header.firstIndex { column in aliases.contains(column) }
    }

    struct Row {
        let line: Int
        let fields: [String]
        let raw: String
    }

    /// Splits the whole text in one pass so a quoted field may contain the
    /// delimiter and line breaks. Blank lines are skipped; `line` is the
    /// 1-based line where the row starts.
    static func rows(in text: String, delimiter: Character) throws -> [Row] {
        var rows: [Row] = []
        var fields: [String] = []
        var field = ""
        var insideQuotes = false
        var line = 1
        var rowLine = 1
        var rowStart = text.startIndex

        func endRow(at end: String.Index) {
            fields.append(field)
            let raw = text[rowStart..<end].trimmingCharacters(in: .whitespaces)
            if !raw.isEmpty { rows.append(Row(line: rowLine, fields: fields, raw: raw)) }
            fields = []
            field = ""
        }

        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            let next = text.index(after: index)
            if insideQuotes {
                if char == "\"" {
                    if next < text.endIndex && text[next] == "\"" {
                        field.append("\"")
                        index = text.index(after: next)
                        continue
                    }
                    insideQuotes = false
                } else {
                    if char.isNewline { line += 1 }
                    field.append(char)
                }
            } else if char == "\"" {
                insideQuotes = true
            } else if char == delimiter {
                fields.append(field)
                field = ""
            } else if char.isNewline {
                endRow(at: index)
                line += 1
                rowLine = line
                rowStart = next
            } else {
                field.append(char)
            }
            index = next
        }
        guard !insideQuotes else { throw StatementImportError.invalidRow(line: rowLine, field: .quotes) }
        endRow(at: text.endIndex)
        return rows
    }

    private static let posixUTC: (Locale, TimeZone) = (Locale(identifier: "en_US_POSIX"), TimeZone(identifier: "UTC") ?? .gmt)

    /// Picked by the field's shape, so "05/02/25" is never read as year 0025.
    private static let dateFormatters: [(Regex<Substring>, DateFormatter)] = [
        (#/\d{1,2}\/\d{1,2}\/\d{4}/#, "dd/MM/yyyy"),
        (#/\d{4}-\d{1,2}-\d{1,2}/#, "yyyy-MM-dd"),
        (#/\d{1,2}\/\d{1,2}\/\d{2}/#, "dd/MM/yy"),
    ].map { pattern, format in
        let formatter = DateFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = posixUTC.1
        formatter.calendar = calendar
        formatter.timeZone = posixUTC.1
        formatter.locale = posixUTC.0
        formatter.isLenient = false
        formatter.dateFormat = format
        return (pattern, formatter)
    }

    private static func parseDate(_ raw: String) -> Date? {
        guard let formatter = dateFormatters.first(where: { raw.wholeMatch(of: $0.0) != nil })?.1 else { return nil }
        return formatter.date(from: raw)
    }

    /// Accepts "1234.56", "1234,56" and the Brazilian "1.234,56" thousands format.
    private static func parseAmount(_ raw: String) -> Decimal? {
        var normalized = raw
        if raw.contains(",") {
            normalized = raw.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        }
        return StatementLimits.amount(from: normalized)
    }
}
