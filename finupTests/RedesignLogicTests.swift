import XCTest
import CoreData
@testable import finup

@MainActor
final class RedesignLogicTests: XCTestCase {
    private let utc = SpendingSummary.calendar

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        utc.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func movement(_ date: Date, _ amount: Decimal, batch: UUID, importedAt: Date = .now) -> Movement {
        Movement(id: .local(NSManagedObjectID()), date: date, amount: amount, title: "x", bankName: "Banco",
                 accountLabel: "Conta", batchID: batch, importedAt: importedAt)
    }

    func testBatchesAggregateAndSortNewestFirst() {
        let old = UUID(), new = UUID()
        let movements = [
            movement(day(2026, 10, 3), -50, batch: old, importedAt: .distantPast),
            movement(day(2026, 11, 1), 1000, batch: new),
            movement(day(2026, 11, 5), -20.5, batch: new),
        ]
        let batches = FinanceStore.batches(movements)
        XCTAssertEqual(batches.map(\.id), [new, old])
        XCTAssertEqual(batches[0].count, 2)
        XCTAssertEqual(batches[0].credits, 1000)
        XCTAssertEqual(batches[0].debits, 20.5)
        XCTAssertEqual(batches[0].firstDay, day(2026, 11, 1))
        XCTAssertEqual(batches[0].lastDay, day(2026, 11, 5))
    }

    func testDaysKeepOnlyTheMonthNewestFirst() {
        let batch = UUID()
        let movements = [day(2026, 11, 2), day(2026, 11, 9), day(2026, 11, 9), day(2026, 10, 31)].map { movement($0, -1, batch: batch) }
        let days = FinanceStore.days(movements, inMonthOf: day(2026, 11, 20))
        XCTAssertEqual(days.map(\.day), [day(2026, 11, 9), day(2026, 11, 2)])
        XCTAssertEqual(days[0].items.count, 2)
    }

    func testDaysFilterByBank() {
        let d = day(2026, 11, 9)
        func m(_ bank: String) -> Movement {
            Movement(id: .local(NSManagedObjectID()), date: d, amount: -1, title: "x", bankName: bank,
                     accountLabel: "Conta", batchID: UUID(), importedAt: .now)
        }
        let all = [m("Nubank"), m("Itaú"), m("Nubank")]
        XCTAssertEqual(FinanceStore.days(all, inMonthOf: d, bank: "Nubank")[0].items.count, 2)
        XCTAssertEqual(FinanceStore.days(all, inMonthOf: d, bank: "Itaú")[0].items.count, 1)
        XCTAssertEqual(FinanceStore.days(all, inMonthOf: d, bank: nil)[0].items.count, 3)
    }

    func testTodayUsesTheLocalCalendarDay() {
        var saoPaulo = Calendar(identifier: .gregorian)
        saoPaulo.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        // 15/11 01:00 in São Paulo is already 15/11 04:00 UTC; 14/11 22:00 local is 15/11 01:00 UTC.
        let lateEvening = saoPaulo.date(from: DateComponents(year: 2026, month: 11, day: 14, hour: 22))!
        XCTAssertEqual(FinanceStore.today(now: lateEvening, calendar: saoPaulo), day(2026, 11, 14))
    }

    func testVoiceFallbackDateUsesLocalCalendarDay() {
        var saoPaulo = Calendar(identifier: .gregorian)
        saoPaulo.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        // 23h do dia 10 local já é dia 11 em UTC; 00h30 do dia 11 local ainda é dia 11.
        let at23 = saoPaulo.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 23))!
        let at0030 = saoPaulo.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 0, minute: 30))!
        XCTAssertEqual(HTTPVoiceAPIClient.resolveEntryDate(rawDate: nil, referenceNow: at23, calendar: saoPaulo), day(2026, 11, 10))
        XCTAssertEqual(HTTPVoiceAPIClient.resolveEntryDate(rawDate: nil, referenceNow: at0030, calendar: saoPaulo), day(2026, 11, 11))
        XCTAssertEqual(FinanceStore.today(now: at0030, calendar: saoPaulo), day(2026, 11, 11))
    }

    func testSavingsNote() {
        XCTAssertNil(LedgerView.savingsNote(MonthBalance(income: 0, spent: 10)))
        XCTAssertEqual(LedgerView.savingsNote(MonthBalance(income: 200, spent: 100))?.good, true)
        let over = LedgerView.savingsNote(MonthBalance(income: 100, spent: 150))
        XCTAssertEqual(over?.good, false)
        XCTAssertTrue(over?.text.contains("50,00") == true)
    }

    func testAmountFieldWorksInCents() {
        let cents = ManualEntryView.cents(from: "4590", current: 0)
        XCTAssertEqual(cents, 4590)
        XCTAssertEqual(ManualEntryView.amountText(cents), "45,90")
        XCTAssertEqual(ManualEntryView.cents(from: "459", current: cents), 459, "backspace")
        XCTAssertEqual(ManualEntryView.cents(from: "", current: 7), 0, "cleared")
        XCTAssertEqual(ManualEntryView.cents(from: "12,3a", current: 0), 123, "paste keeps digits only")
        XCTAssertEqual(ManualEntryView.cents(from: "9999999999", current: 999_999_999), 999_999_999, "capped")
    }

    func testDailyLimitStatus() {
        XCTAssertEqual(DailyLimitView.status(spent: 40, limit: 100).fraction, 0.4, accuracy: 0.001)
        let over = DailyLimitView.status(spent: 120, limit: 100)
        XCTAssertEqual(over.fraction, 1)
        XCTAssertTrue(over.text.contains("passou"))
    }

    func testCompactBarLabel() {
        XCTAssertEqual(SpendingCard.compact(204.4), "R$ 204")
        XCTAssertEqual(SpendingCard.compact(1874), "R$ 1,9 mil")
    }

    func testManualEntryCategoriesAndBanks() {
        XCTAssertEqual(ManualEntryView.categoryOptions(.expense).first?.name, "Alimentação")
        XCTAssertEqual(ManualEntryView.categoryOptions(.income).map(\.name).suffix(3), ["Presente", "Reembolso", "Outros"])
        func movement(_ bank: String, batch: UUID = UUID()) -> Movement {
            Movement(id: .local(NSManagedObjectID()), date: .now, amount: -1, title: "x", bankName: bank,
                     accountLabel: nil, batchID: batch, importedAt: .now)
        }
        let banks = ManualEntryView.importedBanks([movement("Meu Banco"), movement("Voz", batch: VoiceBatchConstants.batchID), movement("")])
        XCTAssertTrue(banks.contains("Meu Banco"))
        XCTAssertFalse(banks.contains("Voz"))
        XCTAssertFalse(banks.contains(""))
    }
}
