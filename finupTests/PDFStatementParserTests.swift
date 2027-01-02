import Foundation
import UIKit
import XCTest
@testable import finup

/// The PDF is the synthetic bill shared with the site; the expected keys were
/// computed outside Swift (sha256 as in web/src/lib/import).
final class PDFStatementParserTests: XCTestCase {
    private func bill() throws -> ParsedStatement {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../web/test/fatura-itau.pdf")
        return try PDFStatementParser().parse(data: Data(contentsOf: url))
    }

    func testSyntheticBill() throws {
        let statement = try bill()
        XCTAssertEqual(statement.transactions.map { "\(Self.iso($0.date))|\($0.amount)|\($0.description)" }, [
            "2025-12-08|480|PAGAMENTO EFETUADO",
            "2025-12-03|-12.5|PADARIA PÃO QUENTE",
            "2025-12-03|-12.5|PADARIA PÃO QUENTE",
            "2025-12-15|-1234.56|LOJA AURORA 04/10",
            "2025-11-30|-99.9|CURSO (ONLINE) 02/12",
            "2025-12-20|-23.45|UBER *TRIP",
            "2025-12-22|50|LOJA AURORA",
            "2025-12-20|-200|GELADEIRA 11/12",
            "2026-01-01|-25|Mensalidade - Plano do Anuidade Diferenciada",
            "2025-12-28|3.99|ESTORNO ENCARGO",
        ])
        let total = Decimal(string: "-1553.92")!
        XCTAssertEqual(statement.bill, StatementBill(stated: total, read: total))
        XCTAssertEqual(statement.account, StatementAccount(bankID: nil, branchID: nil, accountID: "1234", isCard: true))
    }

    func testSameKeysAsTheSite() throws {
        let state = AccountState(banks: [AccountBank(id: "card1", name: "card1", type: .card, color: "#0A84FF", initialCents: 0, main: true)],
                                 categories: [], transactions: [], settings: .init(dailyLimitCents: 0, monthBudgetCents: 0))
        let plan = AccountImport.plan(state, bankId: "card1", transactions: try bill().transactions, inverted: false)
        XCTAssertEqual(plan.rows.map { "\($0.date)|\($0.cents)|\($0.dedupeKey ?? "")|\($0.name)" }, [
            "2025-12-08|48000|hash:1394570b9308935a207ec9f5d73339ab05c58eb17d56786d60716b21c41798ae|PAGAMENTO EFETUADO",
            "2025-12-03|-1250|hash:4ad51323d4dc0d08ca25e0780a7472e895bcf5da13b23dfa1dbef57fd4337432|PADARIA PÃO QUENTE",
            "2025-12-03|-1250|hash:4ad51323d4dc0d08ca25e0780a7472e895bcf5da13b23dfa1dbef57fd4337432#2|PADARIA PÃO QUENTE",
            "2025-12-15|-123456|hash:134dec036c28dd72fc17f14591a01c1958aa92248e0fad404af302550c99d325|LOJA AURORA 04/10",
            "2025-11-30|-9990|hash:e9b2d960d765c451af920dbbb053da0876db2473b88800f4eb8c8823fbc643bd|CURSO (ONLINE) 02/12",
            "2025-12-20|-2345|hash:5218a3fb5b0866dd077a4568e67038c40d1ba547f5349ec5e58f8e276dec434a|UBER *TRIP",
            "2025-12-22|5000|hash:3ff1c8186444de6d2891fad98b6c4685c4c58b3825db2b788ac125e7d56dee21|LOJA AURORA",
            "2025-12-20|-20000|hash:8de248c04ef0d6812891db0d18e5ee2a88f48a5f15645d08c1fbbebac7bada2d|GELADEIRA 11/12",
            "2026-01-01|-2500|hash:e3c23dd00b229f70457097ab9e9914c5fcbf14ca7f16d74c1ba208f0509b8d53|Mensalidade - Plano do Anuidade Diferenciada",
            "2025-12-28|399|hash:32cefba80fbc05b053431aa6be0339f44ddaedb22a6ba71d71566848eb856adf|ESTORNO ENCARGO",
        ])
    }

    func testLocalPreviewTakesTheWholeBill() async throws {
        let container = PersistenceController(inMemory: true).container
        let preview = try await TransactionImporter(container: container)
            .preview(data: try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../web/test/fatura-itau.pdf")),
                     parser: PDFStatementParser(), bankName: "Itaú", accountLabel: "final 1234")
        XCTAssertEqual(preview.transactionsToImport.count, 10)
        XCTAssertTrue(preview.outOfRangeSkipped.isEmpty)
        XCTAssertTrue(preview.isCard)
        XCTAssertNotNil(preview.bill)
    }

    func testTotalThatDoesNotMatchAndMissingCardNumber() throws {
        let statement = try ItauBill.parse([Self.page([
            [(10, "Emissão: 01/01/2026")],
            [(10, "DATA"), (250, "VALOR EM R$")],
            [(10, "03/12"), (40, "PADARIA"), (220, "12,50")],
            [(10, "04/12"), (220, "0,00"), (260, "0,00")],
            [(10, "Total dos lançamentos atuais"), (220, "20,00")],
        ])])
        XCTAssertEqual(statement.transactions.last?.description, "Lançamento sem descrição")
        XCTAssertEqual(statement.bill, StatementBill(stated: -20, read: Decimal(string: "-12.5")!))
        XCTAssertEqual(statement.account?.accountID, "")
    }

    func testDates() {
        func date(_ day: Int, _ month: Int, _ issued: String, _ installment: Int = 1) -> String? {
            let issued = try! Date(issued, strategy: .iso8601.year().month().day())
            return ItauBill.date(day: day, month: month, issued: issued, installment: installment).map(Self.iso)
        }
        XCTAssertEqual(date(28, 12, "2026-01-01"), "2025-12-28")
        XCTAssertEqual(date(15, 9, "2026-01-01", 4), "2025-12-15")
        XCTAssertEqual(date(31, 10, "2026-01-01", 2), "2025-11-30")
        // The annual fee "03/12" already comes with this month's date.
        XCTAssertEqual(date(5, 11, "2026-12-01", 3), "2026-11-05")
        XCTAssertEqual(date(29, 2, "2026-01-01"), "2024-02-29")
        XCTAssertNil(date(31, 2, "2026-01-01"))
    }

    func testRejectedFiles() {
        func assert(_ data: Data, _ expected: StatementImportError, line: UInt = #line) {
            XCTAssertThrowsError(try PDFStatementParser().parse(data: data), line: line) {
                XCTAssertEqual($0 as? StatementImportError, expected, line: line)
            }
        }
        func pdf(_ format: UIGraphicsPDFRendererFormat = .init()) -> Data {
            UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200), format: format).pdfData {
                $0.beginPage()
                ("Outro documento" as NSString).draw(at: CGPoint(x: 10, y: 10))
            }
        }
        let locked = UIGraphicsPDFRendererFormat()
        locked.documentInfo = [kCGPDFContextUserPassword as String: "x", kCGPDFContextOwnerPassword as String: "y"]
        assert(pdf(), .unsupportedPDF)
        assert(pdf(locked), .protectedPDF)
        assert(Data("não é um PDF".utf8), .binaryFile)
    }

    private static func iso(_ date: Date) -> String { date.formatted(.iso8601.year().month().day()) }

    /// One line per row, one glyph per letter; spaces are only a gap.
    private static func page(_ rows: [[(x: Double, text: String)]]) -> [ItauBill.Glyph] {
        rows.enumerated().flatMap { index, cells in
            cells.flatMap { cell in
                var x = cell.x
                return cell.text.compactMap { char -> ItauBill.Glyph? in
                    defer { x += char == " " ? 1.6 : 3 }
                    return char == " " ? nil : ItauBill.Glyph(char: String(char), x: x, end: x + 3, y: 500 - Double(index) * 11, size: 6)
                }
            }
        }
    }
}
