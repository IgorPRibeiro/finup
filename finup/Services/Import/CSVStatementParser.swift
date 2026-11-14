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
    private static let descriptionColumnAliases = ["descricao", "description", "historico", "lancamento", "memo"]
    private static let amountColumnAliases = ["valor", "amount", "value", "valor (r$)"]
    private static let idColumnAliases = ["id", "identificador", "fitid"]

    func parse(data: Data) throws -> [ParsedTransaction] {
        guard let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1) else {
            throw StatementParsingError.unreadableEncoding
        }

        let lines = text.replacingOccurrences(of: "\u{FEFF}", with: "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let headerLine = lines.first else {
            throw StatementParsingError.emptyFile
        }

        let delimiter: Character = headerLine.contains(";") ? ";" : ","
        let header = try Self.splitRow(headerLine, delimiter: delimiter).map {
            $0.trimmingCharacters(in: .whitespaces).folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR")).lowercased()
        }

        guard let dateIndex = Self.index(of: Self.dateColumnAliases, in: header),
              let descriptionIndex = Self.index(of: Self.descriptionColumnAliases, in: header),
              let amountIndex = Self.index(of: Self.amountColumnAliases, in: header) else {
            throw StatementParsingError.malformedRow(
                "Não foi possível identificar as colunas de data, descrição e valor no cabeçalho do CSV."
            )
        }
        let idIndex = Self.index(of: Self.idColumnAliases, in: header)

        var transactions: [ParsedTransaction] = []
        for rawLine in lines.dropFirst() {
            let columns = try Self.splitRow(rawLine, delimiter: delimiter)
            let maxIndex = [dateIndex, descriptionIndex, amountIndex, idIndex].compactMap { $0 }.max() ?? 0
            guard columns.count > maxIndex else {
                throw StatementParsingError.malformedRow(rawLine)
            }

            guard let date = Self.parseDate(columns[dateIndex].trimmingCharacters(in: .whitespaces)) else {
                throw StatementParsingError.malformedRow("Data inválida: \(columns[dateIndex])")
            }
            guard let amount = Self.parseAmount(columns[amountIndex].trimmingCharacters(in: .whitespaces)) else {
                throw StatementParsingError.malformedRow("Valor inválido: \(columns[amountIndex])")
            }

            let description = columns[descriptionIndex].trimmingCharacters(in: .whitespaces)
            let externalIdentifier = idIndex.map { columns[$0].trimmingCharacters(in: .whitespaces) }
                .flatMap { $0.isEmpty ? nil : $0 }

            transactions.append(
                ParsedTransaction(
                    date: date,
                    amount: amount,
                    description: description.isEmpty ? "Lançamento sem descrição" : description,
                    externalIdentifier: externalIdentifier,
                    rawLine: rawLine
                )
            )
        }
        return transactions
    }

    private static func index(of aliases: [String], in header: [String]) -> Int? {
        header.firstIndex { column in aliases.contains(column) }
    }

    /// Splits one CSV row honoring double-quoted fields that may contain the delimiter.
    private static func splitRow(_ line: String, delimiter: Character) throws -> [String] {
        var fields: [String] = []
        var current = ""
        var insideQuotes = false
        let characters = Array(line)
        var index = 0
        while index < characters.count {
            let char = characters[index]
            if char == "\"" {
                if insideQuotes && index + 1 < characters.count && characters[index + 1] == "\"" {
                    current.append("\"")
                    index += 1
                } else {
                    insideQuotes.toggle()
                }
            } else if char == delimiter && !insideQuotes {
                fields.append(current)
                current = ""
            } else {
                current.append(char)
            }
            index += 1
        }
        guard !insideQuotes else { throw StatementParsingError.malformedRow("Aspas não fechadas: \(line)") }
        fields.append(current)
        return fields
    }

    private static func parseDate(_ raw: String) -> Date? {
        let formats = ["dd/MM/yyyy", "yyyy-MM-dd", "dd/MM/yy"]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        for format in formats {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.isLenient = false
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) {
                return date
            }
        }
        return nil
    }

    /// Accepts "1234.56", "1234,56" and the Brazilian "1.234,56" thousands format.
    private static func parseAmount(_ raw: String) -> Decimal? {
        var normalized = raw
        let hasComma = raw.contains(",")
        let hasDot = raw.contains(".")
        if hasComma && hasDot {
            normalized = raw.replacingOccurrences(of: ".", with: "")
            normalized = normalized.replacingOccurrences(of: ",", with: ".")
        } else if hasComma {
            normalized = raw.replacingOccurrences(of: ",", with: ".")
        }
        guard normalized.range(of: "^[+-]?[0-9]+(\\.[0-9]{1,2})?$", options: .regularExpression) != nil else { return nil }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US"))
    }
}
