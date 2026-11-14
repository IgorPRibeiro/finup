//
//  DemoData.swift
//  finup
//

#if DEBUG
import CoreData

/// Synthetic statements for simulator QA. Runs only with the `-seedDemoData`
/// launch argument; goes through the real CSV importer, so dedupe makes it
/// safe to run repeatedly.
enum DemoData {
    static func seedIfRequested(into context: NSManagedObjectContext) {
        guard CommandLine.arguments.contains("-seedDemoData") else { return }
        let calendar = SpendingSummary.calendar
        let today = calendar.startOfDay(for: Date())
        let expenses = [("Mercado", 182.4), ("Padaria", 23.9), ("Uber", 31.5), ("iFood", 64.0), ("Farmácia", 48.7), ("Academia", 99.9), ("Cinema", 56.0)]
        let importer = TransactionImporter(context: context)

        for monthsAgo in 0..<6 {
            let monthStart = calendar.date(byAdding: .month, value: -monthsAgo, to: calendar.dateInterval(of: .month, for: today)!.start)!
            let days = calendar.range(of: .day, in: .month, for: monthStart)!.count
            var rows = ["Data;Descrição;Valor"]
            func row(_ day: Int, _ name: String, _ value: Double) {
                let date = calendar.date(byAdding: .day, value: day - 1, to: monthStart)!
                guard date <= today else { return }
                let parts = calendar.dateComponents([.day, .month, .year], from: date)
                rows.append(String(format: "%02d/%02d/%04d;%@;%.2f", parts.day!, parts.month!, parts.year!, name, value).replacingOccurrences(of: ".", with: ","))
            }
            row(5, "Salário", 5200)
            if monthsAgo % 2 == 0 { row(20, "Bônus", 750) }
            row(10, "Aluguel", -1800)
            for day in 1...days where (day * 7 + monthsAgo) % 3 != 0 {
                let (name, base) = expenses[(day + monthsAgo) % expenses.count]
                row(day, name, -(base + Double((day * 13 + monthsAgo * 5) % 40)))
            }
            guard rows.count > 1,
                  let preview = try? importer.preview(data: Data(rows.joined(separator: "\n").utf8), parser: CSVStatementParser(), bankName: "Banco Demo", accountLabel: "Conta 0001")
            else { continue }
            _ = try? importer.commit(preview)
        }
    }
}
#endif
