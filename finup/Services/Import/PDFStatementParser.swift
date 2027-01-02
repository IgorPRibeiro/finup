//
//  PDFStatementParser.swift
//  finup
//

import Foundation
import PDFKit

/// Itaú credit card bill in PDF, read on the device. The rules and thresholds
/// mirror the site's parser: the description is part of the dedupe key, so both
/// must produce the same text.
struct PDFStatementParser: StatementParser {
    func parse(data: Data) throws -> ParsedStatement {
        guard let document = PDFDocument(data: data) else { throw StatementImportError.binaryFile }
        guard !document.isLocked else { throw StatementImportError.protectedPDF }
        let pages = (0..<document.pageCount).map { index in
            autoreleasepool { document.page(at: index).map(Self.glyphs) ?? [] }
        }
        return try ItauBill.parse(pages)
    }

    private static func glyphs(of page: PDFPage) -> [ItauBill.Glyph] {
        let text = (page.string ?? "") as NSString
        let attributed = page.attributedString
        return (0..<text.length).compactMap { index in
            let range = NSRange(location: index, length: 1)
            let char = text.substring(with: range)
            // PDFKit invents spaces; they are recomputed from the gaps.
            // `characterBounds(at:)` is out of step with `string`, hence the selection.
            guard !char.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let bounds = page.selection(for: range)?.bounds(for: page) else { return nil }
            let font = attributed.flatMap { index < $0.length ? $0.attribute(.font, at: index, effectiveRange: nil) as? UIFont : nil }
            return ItauBill.Glyph(char: char, x: bounds.minX, end: bounds.maxX, y: bounds.minY, size: Double(font?.pointSize ?? 1))
        }
    }
}

/// Glyphs → cells → rows, free of PDFKit.
enum ItauBill {
    struct Glyph {
        let char: String
        let x, end, y, size: Double
    }

    private struct Cell {
        var text: String
        let x: Double
        var end: Double
        let y, size: Double
    }

    private static let wordGap = 0.19 // em: the PDF has no spaces, only gaps (kerning ≈ 0.06, space ≈ 0.26)
    private static let cellGap = 1.0 // em

    static func parse(_ glyphPages: [[Glyph]]) throws -> ParsedStatement {
        let pages = glyphPages.map(cells)
        let text = tight(pages.joined().map(\.text).joined())
        let issue = text.firstMatch(of: #/emissao:([0-9]{2})/([0-9]{2})/([0-9]{4})/#)
            ?? text.firstMatch(of: #/vencimento:([0-9]{2})/([0-9]{2})/([0-9]{4})/#)
        guard let issue, let issued = day(Int(issue.3)!, Int(issue.2)!, Int(issue.1)!),
              let stated = statedTotal(pages) else { throw StatementImportError.unsupportedPDF }
        let card = text.firstMatch(of: #/[0-9]{4}\.?x{4}\.?x{4}\.?([0-9]{4})/#).map { String($0.1) }

        enum Section { case current, payments, future, services }
        var section = Section.current
        var rows: [(date: Date, amount: Decimal, description: String, raw: String, payment: Bool)] = []
        for cells in pages {
            // Up to two table columns, each starting at a "DATA … VALOR EM R$" header.
            var columns: [(key: Double, x: Double, end: Double)] = []
            for header in cells.filter({ tight($0.text) == "data" }).sorted(by: { $0.x < $1.x }) {
                let right = cells.filter { abs($0.y - header.y) < 3 && $0.x > header.x && ["valoremr$", "r$"].contains(tight($0.text)) }
                    .min { $0.x < $1.x }
                let key = (header.x / 10).rounded()
                if let right, !columns.contains(where: { $0.key == key }) {
                    columns.append((key, header.x - 3, right.end + 5))
                }
            }
            for column in columns {
                var lines: [[Cell]] = []
                for cell in cells.filter({ $0.x >= column.x && $0.end <= column.end }).sorted(by: { $0.y > $1.y }) {
                    if let first = lines.last?.first, first.y - cell.y < 3 {
                        lines[lines.count - 1].append(cell)
                    } else {
                        lines.append([cell])
                    }
                }
                /// The service row a following line may still continue.
                var open: (row: Int, x: Double, y: Double)?
                for unsorted in lines {
                    let line = unsorted.sorted { $0.x < $1.x }
                    let head = tight(line[0].text)
                    if head.hasPrefix("pagamentosefetuados") {
                        section = .payments
                    } else if head.hasPrefix("comprasparceladas") {
                        section = .future
                    } else if head.hasPrefix("lancamentos") {
                        section = head.contains("produtoseservicos") ? .services : .current
                    }
                    let date = head.wholeMatch(of: #/([0-9]{2})/([0-9]{2})/#)
                    if let date, let last = line.lastIndex(where: { isAmount($0.text) }), last > 1 {
                        let description = line[1..<last].filter { !isAmount($0.text) }.map(\.text).joined(separator: " ")
                        var installment = 1
                        if let part = description.firstMatch(of: #/([0-9]{2})/([0-9]{2})$/#),
                           let n = Int(part.1), let total = Int(part.2), n >= 1, n <= total {
                            installment = n
                        }
                        open = nil
                        guard section != .future else { continue }
                        let number = rows.count + 1
                        guard let when = self.date(day: Int(date.1)!, month: Int(date.2)!, issued: issued, installment: installment) else {
                            throw StatementImportError.invalidRow(line: number, field: .date)
                        }
                        guard StatementLimits.isPlausible(when) else { throw StatementImportError.dateOutOfRange(line: number) }
                        guard let amount = amount(line[last].text) else {
                            throw StatementImportError.invalidRow(line: number, field: .amount)
                        }
                        rows.append((when, -amount, description, line.map(\.text).joined(separator: " "), section == .payments))
                        guard rows.count <= StatementLimits.maxTransactions else {
                            throw StatementImportError.tooManyTransactions(max: StatementLimits.maxTransactions)
                        }
                        // Only services wrap; under a purchase comes its category and city.
                        if section == .services { open = (rows.count - 1, line[1].x, line[0].y) }
                    } else if let current = open, line.count == 1, abs(line[0].x - current.x) < 3, current.y - line[0].y < 2 * line[0].size {
                        rows[current.row].description += " " + line[0].text
                        rows[current.row].raw += " " + line[0].text
                        open?.y = line[0].y
                    } else {
                        open = nil
                    }
                }
            }
        }
        guard !rows.isEmpty else { throw StatementImportError.emptyFile }

        return ParsedStatement(
            transactions: rows.map {
                ParsedTransaction(date: $0.date, amount: $0.amount, description: $0.description.isEmpty ? "Lançamento sem descrição" : $0.description,
                                  externalIdentifier: nil, rawLine: $0.raw)
            },
            account: StatementAccount(bankID: nil, branchID: nil, accountID: card ?? "", isCard: true),
            bill: StatementBill(stated: stated, read: rows.filter { !$0.payment }.reduce(0) { $0 + $1.amount }))
    }

    /// The bill shows day and month only: the latest candidate not after the
    /// issue date. Installment n shows the purchase day and falls n-1 months later.
    static func date(day: Int, month: Int, issued: Date, installment: Int) -> Date? {
        guard self.day(2000, month, day) != nil else { return nil }
        let year = calendar.component(.year, from: issued)
        var best: Date?
        for back in 0...9 {
            for shift in [0, installment - 1] {
                let months = month - 1 + shift
                let y = year - back + months / 12, m = months % 12 + 1
                guard let first = self.day(y, m, 1), let length = calendar.range(of: .day, in: .month, for: first)?.count,
                      shift > 0 || day <= length,
                      let candidate = self.day(y, m, min(day, length)),
                      candidate <= issued, best.map({ candidate > $0 }) ?? true else { continue }
                best = candidate
            }
        }
        return best
    }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    /// Midnight UTC; `nil` for a day that does not exist.
    private static func day(_ year: Int, _ month: Int, _ day: Int) -> Date? {
        let components = DateComponents(calendar: calendar, year: year, month: month, day: day)
        return components.isValidDate ? components.date : nil
    }

    private static func cells(_ glyphs: [Glyph]) -> [Cell] {
        var lines: [[Glyph]] = []
        for glyph in glyphs.sorted(by: { $0.y > $1.y }) {
            if let previous = lines.last?.last, previous.y - glyph.y < 1.5 {
                lines[lines.count - 1].append(glyph)
            } else {
                lines.append([glyph])
            }
        }
        return lines.flatMap { line in
            var cells: [Cell] = []
            for glyph in line.sorted(by: { $0.x < $1.x }) {
                let gap = cells.last.map { (glyph.x - $0.end) / glyph.size } ?? .infinity
                if gap > cellGap {
                    cells.append(Cell(text: glyph.char, x: glyph.x, end: glyph.end, y: glyph.y, size: glyph.size))
                } else {
                    cells[cells.count - 1].text += (gap > wordGap ? " " : "") + glyph.char
                    cells[cells.count - 1].end = max(cells[cells.count - 1].end, glyph.end)
                }
            }
            return cells
        }
    }

    /// For matching only: no accents, no spaces, lowercase.
    private static func tight(_ text: String) -> String {
        text.folding(options: .diacriticInsensitive, locale: nil).filter { !$0.isWhitespace }.lowercased()
    }

    private static func isAmount(_ text: String) -> Bool {
        tight(text).wholeMatch(of: #/-?[0-9]{1,3}(\.[0-9]{3})*,[0-9]{2}/#) != nil
    }

    /// "-1.234,56" as printed on the bill.
    private static func amount(_ text: String) -> Decimal? {
        StatementLimits.amount(from: tight(text).replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "."))
    }

    /// "Total dos lançamentos atuais", with the app's sign. Matched by the end:
    /// an icon before it can land in the same cell.
    private static func statedTotal(_ pages: [[Cell]]) -> Decimal? {
        for cells in pages {
            for label in cells where tight(label.text).hasSuffix("totaldoslancamentosatuais") {
                let value = cells.filter { abs($0.y - label.y) < 3 && $0.x > label.x && isAmount($0.text) }.min { $0.x < $1.x }
                if let value, let total = amount(value.text) { return -total }
            }
        }
        return nil
    }
}
