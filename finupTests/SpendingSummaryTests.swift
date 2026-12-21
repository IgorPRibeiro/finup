import XCTest
@testable import finup

final class SpendingSummaryTests: XCTestCase {
    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        SpendingSummary.calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private lazy var movements: [(date: Date, amount: Decimal)] = [
        (date(2026, 10, 30), -100),   // previous month
        (date(2026, 11, 5), 5000),    // salary
        (date(2026, 11, 20), 750),    // bonus
        (date(2026, 11, 10), -1800),
        (date(2026, 11, 13), -40),
        (date(2026, 11, 14), -25.5),
        (date(2026, 11, 14), -4.5),
        (date(2026, 12, 1), -999),    // next month
    ]

    func testMonthBalanceIsIncomeMinusSpendingWithinTheMonth() {
        let balance = SpendingSummary.monthBalance(movements, containing: date(2026, 11, 14))
        XCTAssertEqual(balance.income, 5750)
        XCTAssertEqual(balance.spent, 1870)
        XCTAssertEqual(balance.leftover, 3880)
    }

    func testDailyBucketsEndAtReferenceAndIgnoreIncome() {
        let buckets = SpendingSummary.buckets(movements, period: .day, endingAt: date(2026, 11, 14))
        XCTAssertEqual(buckets.count, 7)
        XCTAssertEqual(buckets.first?.start, date(2026, 11, 8))
        XCTAssertEqual(buckets.last?.start, date(2026, 11, 14))
        XCTAssertEqual(buckets.map(\.spent), [0, 0, 1800, 0, 0, 40, 30])
    }

    func testWeeklyBucketsGroupDaysOfTheSameWeek() {
        let buckets = SpendingSummary.buckets(movements, period: .week, endingAt: date(2026, 11, 14))
        XCTAssertEqual(buckets.count, 6)
        // pt_BR weeks start on Sunday: 08/11–14/11/2026.
        XCTAssertEqual(buckets.last?.start, date(2026, 11, 8))
        XCTAssertEqual(buckets.last?.spent, 1870)
    }

    func testMonthlyBucketsSplitAcrossMonths() {
        let buckets = SpendingSummary.buckets(movements, period: .month, endingAt: date(2026, 12, 1))
        XCTAssertEqual(buckets.suffix(3).map(\.spent), [100, 1870, 999])
        XCTAssertEqual(buckets.first?.start, date(2026, 7, 1))
    }

    func testOverspendingYieldsNegativeLeftover() {
        let balance = SpendingSummary.monthBalance([(date(2026, 11, 2), 100), (date(2026, 11, 3), -250)], containing: date(2026, 11, 1))
        XCTAssertEqual(balance.leftover, -150)
    }

    // MARK: - Casos de borda (#15), com o importador real

    @MainActor
    private func imported(_ csv: String, year: Int, month: Int) async throws -> [(date: Date, amount: Decimal)] {
        let importer = TransactionImporter(container: PersistenceController(inMemory: true).container)
        let preview = try await importer.preview(data: Data(csv.utf8), parser: CSVStatementParser(), bankName: "B", accountLabel: nil,
                                             month: DateInterval.month(year: year, month: month))
        return preview.transactionsToImport.map { ($0.date, $0.amount) }
    }

    /// Comportamento ATUAL: estorno (valor positivo) vira income; NAO reduz `spent`.
    @MainActor
    func testRefundCurrentlyCountsAsIncomeAndDoesNotReduceSpent() async throws {
        let rows = try await imported("""
            Data;Descrição;Valor
            05/11/2026;Loja;-100,00
            06/11/2026;Estorno Loja;100,00
            """, year: 2026, month: 11)
        let balance = SpendingSummary.monthBalance(rows, containing: date(2026, 11, 1))
        XCTAssertEqual(balance.spent, 100)
        XCTAssertEqual(balance.income, 100)
    }

    @MainActor
    func testOnlyTheInstallmentOfTheMonthCountsAsSpending() async throws {
        let rows = try await imported("""
            Data;Descrição;Valor
            10/10/2026;Geladeira 1/3;-300,00
            10/11/2026;Geladeira 2/3;-300,00
            10/12/2026;Geladeira 3/3;-300,00
            """, year: 2026, month: 11)
        XCTAssertEqual(rows.count, 1, "só a parcela do mês é importada")
        XCTAssertEqual(SpendingSummary.monthBalance(rows, containing: date(2026, 11, 1)).spent, 300)
    }

    @MainActor
    func testDec31AndJan1FallInTheirOwnMonths() async throws {
        let rows = try await imported("""
            Data;Descrição;Valor
            31/12/2026;Ceia;-10,00
            01/01/2027;Festa;-20,00
            """, year: 2026, month: 12)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(SpendingSummary.monthBalance(rows, containing: date(2026, 12, 15)).spent, 10)
        XCTAssertEqual(SpendingSummary.monthBalance(rows, containing: date(2027, 1, 15)).spent, 0)
    }
}
