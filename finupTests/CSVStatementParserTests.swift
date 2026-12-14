import XCTest
@testable import finup

final class CSVStatementParserTests: XCTestCase {
    func testParsesBrazilianFormatCSV() throws {
        let csv = """
        Data;Descrição;Valor
        03/02/2026;Padaria do bairro;-45,90
        05/02/2026;Salário;1.500,00
        """
        let transactions = try CSVStatementParser().parse(data: csv.data(using: .utf8)!).transactions
        XCTAssertEqual(transactions.count, 2)
        XCTAssertEqual(transactions[0].amount, Decimal(string: "-45.90"))
        XCTAssertEqual(transactions[0].description, "Padaria do bairro")
        XCTAssertEqual(transactions[1].amount, Decimal(string: "1500.00"))
    }

    func testParsesEnglishFormatCSVWithQuotedField() throws {
        let csv = """
        date,description,amount
        2026-02-03,"Market, downtown",-45.90
        """
        let transactions = try CSVStatementParser().parse(data: csv.data(using: .utf8)!).transactions
        XCTAssertEqual(transactions.count, 1)
        XCTAssertEqual(transactions[0].description, "Market, downtown")
        XCTAssertEqual(transactions[0].amount, Decimal(string: "-45.90"))
    }

    func testThrowsWhenHeaderColumnsAreMissing() {
        let csv = """
        col1,col2
        a,b
        """
        XCTAssertThrowsError(try CSVStatementParser().parse(data: csv.data(using: .utf8)!))
    }

    func testRejectsInvalidAmountInsteadOfTruncating() {
        let csv = "Data;Descrição;Valor\n03/02/2026;Teste;12xyz"
        XCTAssertThrowsError(try CSVStatementParser().parse(data: csv.data(using: .utf8)!))
    }

    func testBOMAndEscapedQuotesArePreserved() throws {
        let csv = "\u{FEFF}Data;Descrição;Valor\n03/02/2026;\"Loja \"\"Centro\"\"\";-12,30"
        let rows = try CSVStatementParser().parse(data: Data(csv.utf8)).transactions
        XCTAssertEqual(rows.first?.description, "Loja \"Centro\"")
    }

    func testRejectsUnclosedQuotesAndImpossibleDates() {
        for csv in ["Data;Descrição;Valor\n03/02/2026;\"Loja;-12,30", "Data;Descrição;Valor\n31/02/2026;Loja;-12,30"] {
            XCTAssertThrowsError(try CSVStatementParser().parse(data: Data(csv.utf8)))
        }
    }

    func testThrowsOnEmptyFile() {
        XCTAssertThrowsError(try CSVStatementParser().parse(data: Data()))
    }
}
