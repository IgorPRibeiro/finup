//
//  StatementImportCoordinator.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import UIKit
import UniformTypeIdentifiers
import CoreData

/// Drives the "import a statement" flow from the UI: lets the user pick an
/// OFX/CSV file, asks which bank it belongs to, shows a review summary
/// (amounts, duplicates skipped, month covered) and only then saves it.
final class StatementImportCoordinator: NSObject {
    private weak var presenter: UIViewController?
    private let context: NSManagedObjectContext
    private var pendingBankName: String?
    private var pendingAccountLabel: String?

    init(presenter: UIViewController, context: NSManagedObjectContext) {
        self.presenter = presenter
        self.context = context
    }

    func start() {
        let alert = UIAlertController(
            title: "Importar extrato",
            message: "Informe o banco e a conta ou cartão deste extrato.",
            preferredStyle: .alert
        )
        alert.addTextField {
            $0.placeholder = "Ex.: Banco do Brasil"
            $0.accessibilityLabel = "Banco"
            $0.addTarget(self, action: #selector(self.identityChanged(_:)), for: .editingChanged)
        }
        alert.addTextField {
            $0.placeholder = "Conta ou cartão (ex.: final 1234)"
            $0.accessibilityLabel = "Conta ou cartão"
            $0.addTarget(self, action: #selector(self.identityChanged(_:)), for: .editingChanged)
        }
        alert.addAction(UIAlertAction(title: "Cancelar", style: .cancel))
        alert.addAction(UIAlertAction(title: "Escolher arquivo", style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            let bankName = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let bankName, !bankName.isEmpty,
                  let account = alert?.textFields?.last?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !account.isEmpty else {
                self.showAlert(title: "Identifique a conta", message: "Informe banco e conta/cartão para evitar misturar lançamentos de contas diferentes.")
                return
            }
            self.pendingBankName = bankName
            self.pendingAccountLabel = account
            alert?.dismiss(animated: true) {
                self.presentDocumentPicker()
            }
        })
        alert.actions.last?.isEnabled = false
        presenter?.present(alert, animated: true)
    }

    @objc private func identityChanged(_ sender: UITextField) {
        guard let alert = presenter?.presentedViewController as? UIAlertController else { return }
        alert.actions.last?.isEnabled = alert.textFields?.allSatisfy {
            !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? false
    }

    private func presentDocumentPicker() {
        let ofxType = UTType(filenameExtension: "ofx") ?? .data
        let qfxType = UTType(filenameExtension: "qfx") ?? .data
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [ofxType, qfxType, .commaSeparatedText])
        picker.delegate = self
        presenter?.present(picker, animated: true)
    }

    private func runImport(fileURL: URL) {
        guard let kind = StatementFileKind.detect(fromFileExtension: fileURL.pathExtension) else {
            showAlert(title: "Formato não suportado", message: "Use um arquivo .ofx, .qfx ou .csv.")
            return
        }

        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer { if accessed { fileURL.stopAccessingSecurityScopedResource() } }

        do {
            let data = try Data(contentsOf: fileURL)
            let importer = TransactionImporter(context: context)
            let preview = try importer.preview(
                data: data,
                parser: kind.makeParser(),
                bankName: pendingBankName ?? "Banco não identificado",
                accountLabel: pendingAccountLabel
            )
            presentReview(preview, importer: importer)
        } catch {
            showAlert(title: "Não foi possível importar", message: Self.describe(error))
        }
    }

    private func presentReview(_ preview: ImportPreview, importer: TransactionImporter) {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/yyyy"
        formatter.timeZone = preview.month.start.timeZoneForFormatting

        let monthLabel = formatter.string(from: preview.month.start)
        var lines = [
            "Banco: \(preview.bankName) · \(preview.accountLabel ?? "")",
            "Mês identificado: \(monthLabel)",
            "Novos lançamentos: \(preview.transactionsToImport.count)",
            "Duplicados ignorados: \(preview.duplicatesSkipped.count)",
            "Fora do mês: \(preview.outOfRangeSkipped.count)",
            "Receitas novas: \(money(preview.totalCredits))",
            "Despesas novas: \(money(preview.totalDebits))",
            "Total novo: \(money(preview.netTotal))",
            "Confira os lançamentos e possíveis duplicados no arquivo original. Lançamentos idênticos sem identificador podem ser distintos."
        ]
        if let matches = preview.matchesExpectedTotal {
            lines.append(matches ? "Confere com o total informado." : "Diferença em relação ao total informado: \(money(preview.discrepancy ?? 0))")
        }

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "dd/MM/yyyy"
        dateFormatter.timeZone = TimeZone(identifier: "UTC")
        for transaction in preview.transactionsToImport {
            lines.append("\(dateFormatter.string(from: transaction.date)) · \(transaction.description) · \(money(transaction.amount))")
        }

        let alert = UIAlertController(
            title: "Revisar importação",
            message: lines.joined(separator: "\n"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Cancelar", style: .cancel))
        alert.addAction(UIAlertAction(title: "Confirmar e salvar", style: .default) { [weak self] _ in
            self?.commit(preview, importer: importer)
        })
        presenter?.present(alert, animated: true)
    }

    private func money(_ value: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.currencyCode = "BRL"
        return formatter.string(from: value as NSDecimalNumber) ?? "—"
    }

    private func commit(_ preview: ImportPreview, importer: TransactionImporter) {
        do {
            let count = try importer.commit(preview)
            NotificationCenter.default.post(name: .init("StatementImported"), object: nil)
            showAlert(title: "Importação concluída", message: "\(count) lançamento(s) salvo(s).")
        } catch {
            showAlert(title: "Não foi possível salvar", message: Self.describe(error))
        }
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        presenter?.present(alert, animated: true)
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case StatementParsingError.emptyFile:
            return "O arquivo está vazio."
        case StatementParsingError.unreadableEncoding:
            return "Não foi possível ler a codificação do arquivo."
        case StatementParsingError.malformedRow(let detail):
            return "Lançamento inválido no arquivo: \(detail)"
        case TransactionImporterError.noMonthSelected:
            return "Não foi possível identificar o mês do extrato."
        default:
            return error.localizedDescription
        }
    }
}

extension StatementImportCoordinator: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        controller.dismiss(animated: true) { [weak self] in
            self?.runImport(fileURL: url)
        }
    }
}

private extension Date {
    var timeZoneForFormatting: TimeZone {
        TimeZone(identifier: "UTC") ?? .current
    }
}
