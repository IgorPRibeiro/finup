import XCTest
@testable import finup

final class DedupeKeyTests: XCTestCase {
    func testSameInputsProduceSameKey() {
        let date = Date(timeIntervalSince1970: 0)
        let key1 = DedupeKey.make(bankName: "Banco X", accountLabel: "1234", date: date, amount: -10.5, description: "Padaria", externalIdentifier: nil)
        let key2 = DedupeKey.make(bankName: "Banco X", accountLabel: "1234", date: date, amount: -10.5, description: "Padaria", externalIdentifier: nil)
        XCTAssertEqual(key1, key2)
    }

    func testDifferentAmountProducesDifferentKey() {
        let date = Date(timeIntervalSince1970: 0)
        let key1 = DedupeKey.make(bankName: "Banco X", accountLabel: "1234", date: date, amount: -10.5, description: "Padaria", externalIdentifier: nil)
        let key2 = DedupeKey.make(bankName: "Banco X", accountLabel: "1234", date: date, amount: -10.6, description: "Padaria", externalIdentifier: nil)
        XCTAssertNotEqual(key1, key2)
    }

    func testExternalIdentifierTakesPrecedenceOverHash() {
        let date1 = Date(timeIntervalSince1970: 0)
        let date2 = Date(timeIntervalSince1970: 100000)
        let key1 = DedupeKey.make(bankName: "Banco X", accountLabel: "1234", date: date1, amount: -10.5, description: "Padaria", externalIdentifier: "FIT1")
        let key2 = DedupeKey.make(bankName: "Banco X", accountLabel: "1234", date: date2, amount: -99, description: "Outra coisa", externalIdentifier: "FIT1")
        XCTAssertEqual(key1, key2, "Same external id must produce the same key even if other fields differ")
    }

    func testDifferentAccountsNeverCollide() {
        let date = Date(timeIntervalSince1970: 0)
        let key1 = DedupeKey.make(bankName: "Banco X", accountLabel: "1111", date: date, amount: -10.5, description: "Padaria", externalIdentifier: nil)
        let key2 = DedupeKey.make(bankName: "Banco X", accountLabel: "2222", date: date, amount: -10.5, description: "Padaria", externalIdentifier: nil)
        XCTAssertNotEqual(key1, key2)
    }

    func testOccurrenceKeepsFirstKeyAndSuffixesTheRest() {
        XCTAssertEqual(DedupeKey.occurrence("hash:abc", 1), "hash:abc")
        XCTAssertEqual(DedupeKey.occurrence("hash:abc", 2), "hash:abc#2")
        XCTAssertNotEqual(DedupeKey.occurrence("hash:abc", 2), DedupeKey.occurrence("hash:abc", 3))
    }
}
