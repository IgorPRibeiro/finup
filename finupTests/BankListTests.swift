import XCTest
@testable import finup

@MainActor
final class BankListTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "BankListTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testDefaultWithAndWithoutImported() {
        let list = BankList(defaults: defaults)
        XCTAssertEqual(list.banks(known: []), StatementImportFlow.suggestedBanks.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        XCTAssertEqual(list.banks(known: ["Zeta", "zeta", "Alfa"]), ["Alfa", "Zeta"])
    }

    func testAddUsesImportedSpellingAndRefusesInvalid() {
        let list = BankList(defaults: defaults)
        XCTAssertTrue(list.add("  nubank ", known: ["Nubank"]) == false)  // already listed by default
        list.remove(at: IndexSet(integer: 0), known: ["Nubank"])
        XCTAssertTrue(list.add("nubank", known: ["Nubank"]))
        XCTAssertEqual(list.saved, ["Nubank"])
        XCTAssertFalse(list.add("Nubank", known: ["Nubank"]))
        XCTAssertFalse(list.add("A|B", known: ["Nubank"]))
        XCTAssertFalse(list.add("  ", known: ["Nubank"]))
        XCTAssertTrue(list.add("Meu Banco", known: ["Nubank"]))
        XCTAssertEqual(list.saved, ["Nubank", "Meu Banco"])
    }

    func testRemovePersistsAndReturnsToAvailable() {
        let list = BankList(defaults: defaults)
        let first = list.banks(known: [])[0]
        list.remove(at: IndexSet(integer: 0), known: [])
        XCTAssertFalse(BankList(defaults: defaults).banks(known: []).contains(first))
        XCTAssertTrue(list.available(known: []).contains(first))
    }

    func testRemoveAllStaysEmpty() {
        let list = BankList(defaults: defaults)
        list.remove(at: IndexSet(0..<list.banks(known: []).count), known: [])
        XCTAssertEqual(BankList(defaults: defaults).banks(known: ["Nubank"]), [])
    }

    func testImportedOnlyWhenEdited() {
        let list = BankList(defaults: defaults)
        list.imported("Novo")
        XCTAssertNil(list.saved)
        list.remove(at: IndexSet(integer: 0), known: [])
        list.imported("Novo")
        XCTAssertEqual(list.saved?.last, "Novo")
        list.imported("Novo")
        XCTAssertEqual(list.saved?.filter { $0 == "Novo" }.count, 1)
    }
}
