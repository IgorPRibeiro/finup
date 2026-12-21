//
//  SpendingSummary.swift
//  finup
//

import Foundation

enum SpendingPeriod: String, CaseIterable, Identifiable {
    case day = "Dia"
    case week = "Semana"
    case month = "Mês"

    var id: Self { self }

    var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }

    /// How many buckets the chart shows, ending at the reference period.
    var bucketCount: Int {
        switch self {
        case .day: 7
        case .week: 6
        case .month: 6
        }
    }
}

struct SpendingBucket: Identifiable, Equatable {
    let start: Date
    let spent: Decimal
    var id: Date { start }
}

struct MonthBalance: Equatable {
    let income: Decimal
    let spent: Decimal
    var leftover: Decimal { income - spent }
}

/// One movement as the totals see it.
struct SpendingPoint: Equatable {
    let date: Date
    let amount: Decimal
    var isRefund = false

    /// Refunds count against spending, not as income.
    var isSpending: Bool { amount < 0 || isRefund }
}

/// Aggregates imported movements: negative amounts are spending, positive are
/// income (salary, bonus), except refunds, which reduce spending.
/// Callers pass only real movements (transfers and card-bill payments are
/// filtered out beforehand, see `FinanceStore.points(_:)`).
enum SpendingSummary {
    /// Statement dates are stored at UTC midnight, so bucket in UTC too.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "pt_BR")
        return calendar
    }()

    static func buckets(_ movements: [SpendingPoint], period: SpendingPeriod, endingAt reference: Date) -> [SpendingBucket] {
        let component = period.component
        let last = calendar.dateInterval(of: component, for: reference)!.start
        let starts = (0..<period.bucketCount).reversed().map {
            calendar.date(byAdding: component, value: -$0, to: last)!
        }
        var totals: [Date: Decimal] = [:]
        for movement in movements where movement.isSpending {
            let start = calendar.dateInterval(of: component, for: movement.date)!.start
            totals[start, default: 0] -= movement.amount
        }
        return starts.map { SpendingBucket(start: $0, spent: totals[$0] ?? 0) }
    }

    static func monthBalance(_ movements: [SpendingPoint], containing reference: Date) -> MonthBalance {
        let month = calendar.dateInterval(of: .month, for: reference)!
        let inMonth = movements.filter { month.contains($0.date) && $0.date < month.end }
        return MonthBalance(
            income: inMonth.filter { !$0.isSpending }.reduce(0) { $0 + $1.amount },
            spent: inMonth.filter(\.isSpending).reduce(0) { $0 - $1.amount }
        )
    }
}
