import XCTest
@testable import finup

final class OFXStatementParserTests: XCTestCase {
    private let sampleOFX = """
    OFXHEADER:100
    DATA:OFXSGML
    VERSION:102
    <OFX>
    <BANKMSGSRSV1>
    <STMTTRNRS>
    <STMTRS>
    <BANKTRANLIST>
    <STMTTRN>
    <TRNTYPE>DEBIT
    <DTPOSTED>20260203120000[-3:BRT]
    <TRNAMT>-45.90
    <FITID>FIT001
    <MEMO>PADARIA DO BAIRRO
    </STMTTRN>
    <STMTTRN>
    <TRNTYPE>CREDIT
    <DTPOSTED>20260205000000
    <TRNAMT>1500.00
    <FITID>FIT002
    <NAME>SALARIO
    </STMTTRN>
    <STMTTRN>
    <TRNTYPE>DEBIT
    <DTPOSTED>20260128000000
    <TRNAMT>-200.00
    <FITID>FIT003
    <MEMO>MES ANTERIOR
    </STMTTRN>
    </BANKTRANLIST>
    </STMTRS>
    </STMTTRNRS>
    </BANKMSGSRSV1>
    </OFX>
    """

    func testParsesAllTransactions() throws {
        let data = sampleOFX.data(using: .utf8)!
        let transactions = try OFXStatementParser().parse(data: data).transactions
        XCTAssertEqual(transactions.count, 3)

        let first = transactions[0]
        XCTAssertEqual(first.amount, Decimal(string: "-45.90"))
        XCTAssertEqual(first.description, "PADARIA DO BAIRRO")
        XCTAssertEqual(first.externalIdentifier, "FIT001")

        let second = transactions[1]
        XCTAssertEqual(second.amount, Decimal(string: "1500.00"))
        XCTAssertEqual(second.description, "SALARIO")
    }

    func testLowercaseTagsAndInvalidCurrency() throws {
        let rows = try OFXStatementParser().parse(data: Data(sampleOFX.lowercased().utf8)).transactions
        XCTAssertEqual(rows.count, 3)
        XCTAssertThrowsError(try OFXStatementParser().parse(data: Data(("<CURDEF>USD\n" + sampleOFX).utf8)))
    }

    func testThrowsOnEmptyFile() {
        let data = Data()
        XCTAssertThrowsError(try OFXStatementParser().parse(data: data))
    }

    func testThrowsWhenNoTransactionsFound() {
        let data = "<OFX></OFX>".data(using: .utf8)!
        XCTAssertThrowsError(try OFXStatementParser().parse(data: data))
    }

    func testThrowsOnMissingAmount() {
        let broken = """
        <STMTTRN>
        <DTPOSTED>20260203000000
        <FITID>FIT009
        <MEMO>SEM VALOR
        </STMTTRN>
        """
        XCTAssertThrowsError(try OFXStatementParser().parse(data: broken.data(using: .utf8)!))
    }
}
