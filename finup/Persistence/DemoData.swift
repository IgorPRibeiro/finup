//
//  DemoData.swift
//  finup
//

#if DEBUG
import CoreData

/// Synthetic statements for simulator QA. Runs only with the `-seedDemoData`
/// launch argument in a `.qa` bundle (never the real app's store); goes
/// through the real CSV importer, so dedupe makes it safe to run repeatedly.
enum DemoData {
    static func seedIfRequested(into persistence: PersistenceController) async {
        guard CommandLine.arguments.contains("-seedDemoData"),
              Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true,
              persistence.loadError == nil else { return }
        let calendar = SpendingSummary.calendar
        let today = calendar.startOfDay(for: Date())
        guard let currentMonth = calendar.dateInterval(of: .month, for: today)?.start else { return }
        let expenses = [("Mercado", 182.4), ("Padaria", 23.9), ("Uber", 31.5), ("iFood", 64.0), ("Farmácia", 48.7), ("Academia", 99.9), ("Cinema", 56.0)]
        let importer = TransactionImporter(container: persistence.container)

        for monthsAgo in 0..<6 {
            guard let monthStart = calendar.date(byAdding: .month, value: -monthsAgo, to: currentMonth),
                  let days = calendar.range(of: .day, in: .month, for: monthStart)?.count else { continue }
            var rows = ["Data;Descrição;Valor"]
            func row(_ day: Int, _ name: String, _ value: Double) {
                guard let date = calendar.date(byAdding: .day, value: day - 1, to: monthStart), date <= today else { return }
                let parts = calendar.dateComponents([.day, .month, .year], from: date)
                rows.append(String(format: "%02d/%02d/%04d;%@;%.2f", parts.day ?? 1, parts.month ?? 1, parts.year ?? 2000, name, value).replacingOccurrences(of: ".", with: ","))
            }
            row(5, "Salário", 5200)
            if monthsAgo % 2 == 0 { row(20, "Bônus", 750) }
            row(10, "Aluguel", -1800)
            for day in 1...days where (day * 7 + monthsAgo) % 3 != 0 {
                let (name, base) = expenses[(day + monthsAgo) % expenses.count]
                row(day, name, -(base + Double((day * 13 + monthsAgo * 5) % 40)))
            }
            guard rows.count > 1,
                  let preview = try? await importer.preview(data: Data(rows.joined(separator: "\n").utf8), parser: CSVStatementParser(), bankName: "Banco Demo", accountLabel: "Conta 0001")
            else { continue }
            _ = try? await importer.commit(preview)
        }
        await MainActor.run { NotificationCenter.default.post(name: .init("StatementImported"), object: nil) }
    }
}
#endif
