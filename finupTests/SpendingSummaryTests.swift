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
}
