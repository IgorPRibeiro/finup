import Foundation
import XCTest
@testable import finup

/// The expected values come from the site's own code (web/src/lib/import,
/// quickEntry.ts), run with node over these same synthetic bytes.
final class AccountImportTests: XCTestCase {
    private struct Fixture {
        let fileName: String
        let bankId: String
        let inverted: Bool
        let duplicates: Int
        let base64: String
        /// date|cents|category|isTransfer|dedupeKey|name
        let rows: [String]
    }

    /// CP1252, with and without FITID, FITID at and over the 200 limit, one FITID repeated.
    private static let ofx = Fixture(
        fileName: "extrato.ofx", bankId: "b1", inverted: false, duplicates: 1,
        base64: "T0ZYSEVBREVSOjEwMA0KREFUQTpPRlhTR01MDQpFTkNPRElORzpVU0FTQ0lJDQpDSEFSU0VUOjEyNTINCg0KPE9GWD4NCjxCQU5LVFJBTkxJU1Q+DQo8U1RNVFRSTj4NCjxUUk5UWVBFPk9USEVSDQo8RFRQT1NURUQ+MjAyNjExMDMxMjAwMDBbLTM6QlJUXQ0KPFRSTkFNVD4tMjUuOTANCjxGSVRJRD5GSVQtMDAxDQo8TkFNRT5QQURBUklBIFPDTyBKT8NPDQo8TUVNTz5DQUbJIJYgk0RVUExPlCCADQo8L1NUTVRUUk4+DQo8U1RNVFRSTj4NCjxUUk5UWVBFPk9USEVSDQo8RFRQT1NURUQ+MjAyNjExMDQxMjAwMDBbLTM6QlJUXQ0KPFRSTkFNVD4tOS45MA0KPE5BTUU+VWJlciAqVHJpcA0KPC9TVE1UVFJOPg0KPFNUTVRUUk4+DQo8VFJOVFlQRT5PVEhFUg0KPERUUE9TVEVEPjIwMjYxMTA0MTIwMDAwWy0zOkJSVF0NCjxUUk5BTVQ+LTkuOTANCjxOQU1FPlVCRVIgKlRSSVAgDQo8L1NUTVRUUk4+DQo8U1RNVFRSTj4NCjxUUk5UWVBFPk9USEVSDQo8RFRQT1NURUQ+MjAyNjExMDUxMjAwMDBbLTM6QlJUXQ0KPFRSTkFNVD4xNTAwLDAwDQo8RklUSUQ+eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHgNCjxOQU1FPlNBTMFSSU8gTUVOU0FMDQo8L1NUTVRUUk4+DQo8U1RNVFRSTj4NCjxUUk5UWVBFPk9USEVSDQo8RFRQT1NURUQ+MjAyNjExMDUxMjAwMDBbLTM6QlJUXQ0KPFRSTkFNVD4xMC4wMA0KPEZJVElEPnl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXl5eXkNCjxOQU1FPkVTVE9STk8gTE9KQQ0KPC9TVE1UVFJOPg0KPFNUTVRUUk4+DQo8VFJOVFlQRT5PVEhFUg0KPERUUE9TVEVEPjIwMjYxMTA1MTIwMDAwWy0zOkJSVF0NCjxUUk5BTVQ+MTAuMDANCjxGSVRJRD56enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6enp6eg0KPE5BTUU+RVNUT1JOTyBMT0pBDQo8L1NUTVRUUk4+DQo8U1RNVFRSTj4NCjxUUk5UWVBFPk9USEVSDQo8RFRQT1NURUQ+MjAyNjExMDYxMjAwMDBbLTM6QlJUXQ0KPFRSTkFNVD4wLjAwDQo8RklUSUQ+RklULVpFUk8NCjwvU1RNVFRSTj4NCjxTVE1UVFJOPg0KPFRSTlRZUEU+T1RIRVINCjxEVFBPU1RFRD4yMDI2MTEwNzEyMDAwMFstMzpCUlRdDQo8VFJOQU1UPi0xMi4wMA0KPEZJVElEPkZJVC0wMDENCjxOQU1FPkZhcm3hY2lhIENlbnRyYWwNCjwvU1RNVFRSTj4NCjxTVE1UVFJOPg0KPFRSTlRZUEU+T1RIRVINCjxEVFBPU1RFRD4yMDI2MTEwODEyMDAwMFstMzpCUlRdDQo8VFJOQU1UPis3LjUNCjxGSVRJRD4NCjxOQU1FPkRlcPNzaXRvIGF2dWxzbw0KPC9TVE1UVFJOPg0KPC9CQU5LVFJBTkxJU1Q+DQo8L09GWD4NCg==",
        rows: [
            "2026-11-03|-2590|alim|false|ext:b1|FIT-001|PADARIA SÃO JOÃO - CAFÉ – “DUPLO” €",
            "2026-11-04|-990|transp|false|hash:44b63130c0546af79847bd0b9b46eab76fb2ad572b3edb4d19e3863805c71664|Uber *Trip",
            "2026-11-04|-990|transp|false|hash:44b63130c0546af79847bd0b9b46eab76fb2ad572b3edb4d19e3863805c71664#2|UBER *TRIP",
            "2026-11-05|150000|salario|false|ext:b1|sha256:17f5e6ed54a8109d97483057fd3282449a6f4ebaf8d567c66893e23bdfe5fd3b|SALÁRIO MENSAL",
            "2026-11-05|1000|compras|false|ext:b1|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy|ESTORNO LOJA",
            "2026-11-05|1000|compras|false|ext:b1|sha256:f31572df4daee4ea87b703dd98e8dd4da41bc65b51ef98ab55b8358152be69dd|ESTORNO LOJA",
            "2026-11-06|0|outros|false|ext:b1|FIT-ZERO|Lançamento sem descrição",
            "2026-11-08|750|outros|false|hash:5b1d98b494640c6fd9fe49431641cc38a44dd9d7f870498b228d0a1cd4867008|Depósito avulso",
        ])

    /// Identical rows, accents, spaces, quotes, thousands, zero, an emoji at the 200th unit.
    private static let csv = Fixture(
        fileName: "extrato.csv", bankId: "b1", inverted: false, duplicates: 0,
        base64: "77u/RGF0YTtEZXNjcmnDp8OjbztWYWxvcjtJZGVudGlmaWNhZG9yDQowMy8xMS8yMDI2O1BhZGFyaWEgUMOjbyBRdWVudGU7LTEyLDUwOw0KMDMvMTEvMjAyNjtQYWRhcmlhIFDDo28gUXVlbnRlOy0xMiw1MDsNCjAzLzExLzIwMjY7ICBQQURBUklBIFDDg08gUVVFTlRFICA7LTEyLDUwOw0KMjAyNi0xMS0wNDsiTG9qYSAiIkF1cm9yYSIiOyBtYXRyaXoiOy0xLjIzNCw1NjsNCjA1LzExLzI2O0FqdXN0ZTswLDAwOw0KMDYvMTEvMjAyNjthYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFh8J+YgCBmaW07LTEsMDA7DQowNy8xMS8yMDI2O1BhZ2FtZW50byBkZSBmYXR1cmE7LTUwMCwwMDsgSUQgNyANCjA4LzExLzIwMjY7OzI1LjAwOw0KMDkvMTEvMjAyNjsiTWVyY2Fkbw0Kc2VndW5kYSBsaW5oYSI7LTMsMTA7DQo=",
        rows: [
            "2026-11-03|-1250|alim|false|hash:06b44de6f7ca544cb2ade45ca7efb15b5044964f1b6e40d0fe5b3f137b60a73c|Padaria Pão Quente",
            "2026-11-03|-1250|alim|false|hash:06b44de6f7ca544cb2ade45ca7efb15b5044964f1b6e40d0fe5b3f137b60a73c#2|Padaria Pão Quente",
            "2026-11-03|-1250|alim|false|hash:06b44de6f7ca544cb2ade45ca7efb15b5044964f1b6e40d0fe5b3f137b60a73c#3|PADARIA PÃO QUENTE",
            "2026-11-04|-123456|compras|false|hash:dba7a2782261674874e356f7be376f8961b9c8114f5e3ab735e9eb3ff506edc3|Loja \"Aurora\"; matriz",
            "2026-11-05|0|outros|false|hash:2bd6328d6f133a02f728d37d0ce7852fd4e5a3adf1d8209e4d440e0a3e6c99c6|Ajuste",
            "2026-11-06|-100|outros|false|hash:92fcfe732fad7185d4e27290ae1fbe8c110d33aef8bd438f4ecb7ab5cf1003e4|aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa�",
            "2026-11-07|-50000|outros|true|ext:b1|ID 7|Pagamento de fatura",
            "2026-11-08|2500|outros|false|hash:0103c49f1b8396816829a01acd51eab7c76e20ef69179f4bee97032bf4bc3393|Lançamento sem descrição",
            "2026-11-09|-310|alim|false|hash:55475b5a5d98d295888deb94a5074f6f8d1aaa35a491fbccd94290aa48a98b1d|Mercado\r\nsegunda linha",
        ])

    /// The same CSV as a card bill with the signs inverted: same hashes of the original values.
    private static let card = Fixture(
        fileName: "fatura.csv", bankId: "card1", inverted: true, duplicates: 0,
        base64: "77u/RGF0YTtEZXNjcmnDp8OjbztWYWxvcjtJZGVudGlmaWNhZG9yDQowMy8xMS8yMDI2O1BhZGFyaWEgUMOjbyBRdWVudGU7LTEyLDUwOw0KMDMvMTEvMjAyNjtQYWRhcmlhIFDDo28gUXVlbnRlOy0xMiw1MDsNCjAzLzExLzIwMjY7ICBQQURBUklBIFDDg08gUVVFTlRFICA7LTEyLDUwOw0KMjAyNi0xMS0wNDsiTG9qYSAiIkF1cm9yYSIiOyBtYXRyaXoiOy0xLjIzNCw1NjsNCjA1LzExLzI2O0FqdXN0ZTswLDAwOw0KMDYvMTEvMjAyNjthYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFh8J+YgCBmaW07LTEsMDA7DQowNy8xMS8yMDI2O1BhZ2FtZW50byBkZSBmYXR1cmE7LTUwMCwwMDsgSUQgNyANCjA4LzExLzIwMjY7OzI1LjAwOw0KMDkvMTEvMjAyNjsiTWVyY2Fkbw0Kc2VndW5kYSBsaW5oYSI7LTMsMTA7DQo=",
        rows: [
            "2026-11-03|1250|alim|false|hash:f314ec3e8d93ba0623a4299c6dee76a3b1db3e3344cbfb9e595e4d05a02e349c|Padaria Pão Quente",
            "2026-11-03|1250|alim|false|hash:f314ec3e8d93ba0623a4299c6dee76a3b1db3e3344cbfb9e595e4d05a02e349c#2|Padaria Pão Quente",
            "2026-11-03|1250|alim|false|hash:f314ec3e8d93ba0623a4299c6dee76a3b1db3e3344cbfb9e595e4d05a02e349c#3|PADARIA PÃO QUENTE",
            "2026-11-04|123456|compras|false|hash:64c803413f38c8fdc0f4e5597c24496ef82f4388c5f704890da2b018e9b4bac5|Loja \"Aurora\"; matriz",
            "2026-11-05|0|outros|false|hash:36586480b8067022ceaf4be8cd8a9d8d6abdf3bd96c03e4de624ed2d7c837d35|Ajuste",
            "2026-11-06|100|outros|false|hash:97e7660386ad22549da68d87b9c1a3b295718d2e196c718c7ddcabbb1757e211|aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa�",
            "2026-11-07|50000|outros|true|ext:card1|ID 7|Pagamento de fatura",
            "2026-11-08|-2500|outros|false|hash:930df65ab897439220f70238afe2e05cf96834146e701c6060fbf7abb578b517|Lançamento sem descrição",
            "2026-11-09|310|alim|false|hash:df20530f79c656890fdfbf8959d3e43b2f9ceba787833bf8db5605aa071b209c|Mercado\r\nsegunda linha",
        ])

    private static let categories = [
        ("alim", "gasto"), ("transp", "gasto"), ("moradia", "gasto"), ("contas", "gasto"), ("saude", "gasto"), ("lazer", "gasto"),
        ("compras", "gasto"), ("salario", "receita"), ("freela", "receita"), ("invest", "receita"), ("outros", "ambos"),
    ].map { AccountCategory(id: $0.0, name: $0.0, icon: "dots", color: "#AEAEB2", kind: .init(rawValue: $0.1)!) }

    private static func bank(_ id: String, _ type: AccountBank.Kind) -> AccountBank {
        AccountBank(id: id, name: id, type: type, color: "#0A84FF", initialCents: 0, main: id == "b1")
    }

    private let state = AccountState(banks: [AccountImportTests.bank("b1", .checking), AccountImportTests.bank("card1", .card)],
                                     categories: AccountImportTests.categories, transactions: [],
                                     settings: .init(dailyLimitCents: 0, monthBudgetCents: 0))

    private func parse(_ fixture: Fixture) throws -> [ParsedTransaction] {
        let kind = try XCTUnwrap(StatementFileKind.detect(fromFileExtension: (fixture.fileName as NSString).pathExtension))
        return try kind.makeParser().parse(data: try XCTUnwrap(Data(base64Encoded: fixture.base64))).transactions
    }

    func testSameKeysNamesAndCategoriesAsTheSite() throws {
        for fixture in [Self.ofx, Self.csv, Self.card] {
            let parsed = try parse(fixture)
            let plan = AccountImport.plan(state, bankId: fixture.bankId, transactions: parsed, inverted: fixture.inverted)
            let changes = try AccountImport.importChanges(state, rows: plan.rows)

            XCTAssertEqual(changes.put.transactions.map {
                "\($0.date)|\($0.cents)|\($0.categoryId)|\($0.isTransfer)|\($0.dedupeKey ?? "")|\($0.name)"
            }, fixture.rows, fixture.fileName)
            XCTAssertEqual(plan.duplicates, fixture.duplicates, fixture.fileName)
            XCTAssertEqual(Set(plan.rows.map(\.id)).count, plan.rows.count)
            XCTAssertTrue(plan.rows.allSatisfy { $0.id == $0.id.lowercased() && $0.source == .imported && $0.bankId == fixture.bankId })

            // Importing the same file again finds nothing new.
            let again = AccountImport.plan(state.applying(changes), bankId: fixture.bankId, transactions: parsed, inverted: fixture.inverted)
            XCTAssertEqual(again.rows.count, 0, fixture.fileName)
            XCTAssertEqual(again.duplicates, parsed.count, fixture.fileName)
            XCTAssertTrue(try AccountImport.importChanges(state, rows: again.rows).isEmpty)
        }
    }

    func testSameSuggestionsAsTheSite() {
        let expected = [
            ("Uber *Trip", "transp", "outros"),
            ("PIX 99", "transp", "outros"),
            ("Compra R$ 1.299", "compras", "outros"),
            ("Táxi aeroporto", "transp", "outros"),
            ("Café da manhã", "alim", "outros"),
            ("Medição de obra", "outros", "outros"),
            ("Médico particular", "saude", "outros"),
            ("Luzia Modas", "outros", "outros"),
            ("Conta de luz", "contas", "outros"),
            ("Barbearia", "outros", "outros"),
            ("Bar do Zé", "lazer", "outros"),
            ("Showroom", "outros", "outros"),
            ("Salário", "outros", "salario"),
            ("Projeto X", "outros", "freela"),
            ("Comprovante", "outros", "outros"),
            ("Loja ébar", "compras", "outros"),
            ("nºbar", "lazer", "outros"),
            ("metrô", "transp", "outros"),
        ]
        for (text, spending, income) in expected {
            XCTAssertEqual(AccountRules.guessCategory(text, kind: .spending, categories: Self.categories), spending, text)
            XCTAssertEqual(AccountRules.guessCategory(text, kind: .income, categories: Self.categories), income, text)
        }
    }

    private func row(_ id: String, _ bank: String, _ cents: Int, _ name: String = "Pix", date: String = "2026-11-10",
                     source: AccountTransaction.Source = .imported, transfer: Bool = false, byUser: Bool = false) -> AccountTransaction {
        AccountTransaction(id: id, date: date, name: name, categoryId: "outros", bankId: bank, cents: cents, source: source,
                           isTransfer: transfer, transferSetByUser: byUser, dedupeKey: source == .manual ? nil : "k" + id)
    }

    func testImportMarksBothSidesAndLeavesManualAndHandMarkedAlone() throws {
        var state = state
        state.banks.append(Self.bank("b2", .savings))
        state.transactions = [
            row("old", "b1", -5_000),
            row("manual", "b1", -700, source: .manual),
            row("byUser", "b1", -900, byUser: true),
            row("stale", "b1", -1_234, "Mercado", transfer: true),
        ]
        let rows = [row("in", "b2", 5_000, date: "2026-11-12"), row("m", "b2", 700), row("u", "b2", 900)]

        let changes = try AccountImport.importChanges(state, rows: rows)

        // New rows first, then only the older movements whose mark changed.
        XCTAssertEqual(changes.put.transactions.map(\.id), ["in", "m", "u", "old", "stale"])
        XCTAssertEqual(changes.put.transactions.map(\.isTransfer), [true, false, false, true, false])
    }

    func testSpendingKind() {
        XCTAssertEqual(AccountRules.spendingKind(cents: -1, name: "Mercado", isCard: false), .spending)
        XCTAssertEqual(AccountRules.spendingKind(cents: 1, name: "Estorno mercado", isCard: false), .spending)
        XCTAssertEqual(AccountRules.spendingKind(cents: 1, name: "Loja X", isCard: true), .spending)
        XCTAssertEqual(AccountRules.spendingKind(cents: 1, name: "Pagamento recebido", isCard: true), .income)
        XCTAssertEqual(AccountRules.spendingKind(cents: 1, name: "Pix recebido", isCard: false), .income)
    }

    func testApplyingKeepsPositionAppendsNewAndDropsSkipped() {
        var state = state
        state.transactions = [row("a", "b1", 1), row("b", "b1", 2), row("c", "b1", 3)]
        var changes = AccountChanges()
        changes.put.transactions = [row("new", "b1", 4), row("b", "b1", 20), row("refused", "b1", 5)]
        changes.delete.transactions = ["a"]
        changes.settings = .init(dailyLimitCents: 1, monthBudgetCents: 2)

        let next = state.applying(changes, skipping: ["refused"])

        XCTAssertEqual(next.transactions.map(\.id), ["b", "c", "new"])
        XCTAssertEqual(next.transactions.map(\.cents), [20, 3, 4])
        XCTAssertEqual(next.settings, changes.settings)
        XCTAssertEqual(next.banks, state.banks)
    }

    func testOverTheLimitsOfOneCallIsRefused() {
        func refused(_ rows: [AccountTransaction]) -> Bool {
            do {
                _ = try AccountImport.importChanges(state, rows: rows)
                return false
            } catch { return error as? StatementImportError == .tooManyTransactions(max: 5_000) }
        }
        let small = (0...5_000).map { row("r\($0)", "b1", -1, "x") }
        XCTAssertFalse(refused(Array(small.prefix(5_000))))
        XCTAssertTrue(refused(small), "5,001 movements")
        // Under the count but over 2 MB.
        XCTAssertTrue(refused((0..<5_000).map { row("r\($0)", "b1", -1, String(repeating: "é", count: 200)) }))
    }
}
