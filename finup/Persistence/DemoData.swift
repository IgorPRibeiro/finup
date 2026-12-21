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
            let header = "Data;Descrição;Valor"
            var rows = [header], card = [header], second = [header]
            func row(_ day: Int, _ name: String, _ value: Double, into file: inout [String]) {
                guard let date = calendar.date(byAdding: .day, value: day - 1, to: monthStart), date <= today else { return }
                let parts = calendar.dateComponents([.day, .month, .year], from: date)
                file.append(String(format: "%02d/%02d/%04d;%@;%.2f", parts.day ?? 1, parts.month ?? 1, parts.year ?? 2000, name, value).replacingOccurrences(of: ".", with: ","))
            }
            row(5, "Salário", 5200, into: &rows)
            if monthsAgo % 2 == 0 { row(20, "Bônus", 750, into: &rows) }
            row(10, "Aluguel", -1800, into: &rows)
            for day in 1...days where (day * 7 + monthsAgo) % 3 != 0 {
                let (name, base) = expenses[(day + monthsAgo) % expenses.count]
                row(day, name, -(base + Double((day * 13 + monthsAgo * 5) % 40)), into: &rows)
            }
            // Card bill and own transfer: amounts no expense above can have.
            row(8, "Pagamento de fatura", -612.35, into: &rows)
            row(8, "Pagamento recebido", 612.35, into: &card)
            row(3, "Livraria", -289.25, into: &card)
            row(9, "Eletrônicos", -454.35, into: &card)
            row(15, "Restaurante", -131.15, into: &card)
            row(17, "Estorno Eletrônicos", 54.35, into: &card)
            row(12, "Transferência enviada", -1234.56, into: &rows)
            row(12, "Transferência recebida", 1234.56, into: &second)

            let files = [(rows, "Banco Demo", "Conta 0001", false), (card, "Cartão Demo", "Cartão 0002", true),
                         (second, "Banco Demo 2", "Conta 0003", false)]
            for (file, bank, account, isCard) in files where file.count > 1 {
                guard let preview = try? await importer.preview(data: Data(file.joined(separator: "\n").utf8), parser: CSVStatementParser(),
                                                                bankName: bank, accountLabel: account, isCard: isCard)
                else { continue }
                _ = try? await importer.commit(preview)
            }
        }
        await MainActor.run { NotificationCenter.default.post(name: .init("StatementImported"), object: nil) }
    }
}
#endif
