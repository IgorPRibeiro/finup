//
//  StatementImportCoordinator.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import UIKit
import SwiftUI
import UniformTypeIdentifiers
import CoreData

/// Drives the "import a statement" flow from the UI: picks an OFX/CSV/PDF file,
/// then hosts `StatementImportView` (bank/account, review, errors, progress).
@MainActor
final class StatementImportCoordinator: NSObject {
    private weak var presenter: UIViewController?
    private let importer: TransactionImporter
    private let account: Account?
    /// Our own copy of the picked file (`asCopy`), deleted when the flow ends.
    private var pickedFile: URL?

    init(presenter: UIViewController, container: NSPersistentContainer, account: Account? = nil) {
        self.account = account
        self.presenter = presenter
        self.importer = TransactionImporter(container: container)
    }

    /// One import at a time: ignored while the picker or the sheet is up.
    /// What is on screen is the source of truth, so a failed presentation
    /// can never leave the button stuck.
    func start() {
        guard let presenter, presenter.presentedViewController == nil else { return }
        discardPickedFile()
        Self.removeLeftoverCopies()
        // With an account nothing goes through the local store.
        let usesStore = account?.isActive != true
        if usesStore { PersistenceController.shared.loadStores() }
        if usesStore && PersistenceController.shared.loadError != nil {
            present(StatementImportFlow(importer: importer, failure: .storeUnavailable))
        } else if let file = Self.qaImportFile() {
            presentFlow(for: file)
        } else {
            presentDocumentPicker()
        }
    }

    /// Simulator QA only (`.qa` bundle, DEBUG): `-qaImportFile <path>` (or the
    /// same user default; clear it with `defaults delete`) skips the system
    /// picker, which UI automation cannot drive, copying the file to tmp like
    /// `asCopy` does.
    private static func qaImportFile() -> URL? {
        #if DEBUG
        guard Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true,
              let path = UserDefaults.standard.string(forKey: "qaImportFile") else { return nil }
        let source = URL(fileURLWithPath: path)
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent(qaCopyPrefix + UUID().uuidString)
            .appendingPathExtension(source.pathExtension)
        return (try? FileManager.default.copyItem(at: source, to: copy)).map { copy }
        #else
        return nil
        #endif
    }

    private func presentDocumentPicker() {
        let ofxType = UTType(filenameExtension: "ofx") ?? .data
        let qfxType = UTType(filenameExtension: "qfx") ?? .data
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [ofxType, qfxType, .commaSeparatedText, .pdf], asCopy: true)
        picker.delegate = self
        presenter?.present(picker, animated: true)
    }

    private static let qaCopyPrefix = "qa-import-"

    /// Copies left behind if the app died mid-import: `asCopy` puts them in
    /// `tmp/<bundle id>-Inbox`. Only those and QA copies; tmp holds other files.
    static func removeLeftoverCopies() {
        let fileManager = FileManager.default
        let tmp = fileManager.temporaryDirectory
        for url in (try? fileManager.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? []
        where url.lastPathComponent.hasSuffix("-Inbox") || url.lastPathComponent.hasPrefix(qaCopyPrefix) {
            try? fileManager.removeItem(at: url)
        }
    }

    /// Keeps the raw statement unreadable while the device is locked.
    private func presentFlow(for file: URL) {
        pickedFile = file
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: file.path)
        present(StatementImportFlow(importer: importer, fileURL: file, account: account))
    }

    private func present(_ flow: StatementImportFlow) {
        flow.onExit = { [weak self] exit in self?.finish(exit) }
        let host = UIHostingController(rootView: StatementImportView(flow: flow))
        host.presentationController?.delegate = self
        presenter?.present(host, animated: true)
    }

    private func finish(_ exit: StatementImportFlow.Exit) {
        guard let sheet = presenter?.presentedViewController, !sheet.isBeingDismissed else { return }
        discardPickedFile()
        sheet.dismiss(animated: true) { [weak self] in
            if exit == .pickAnother { self?.presentDocumentPicker() }
        }
    }

    private func discardPickedFile() {
        if let pickedFile {
            try? FileManager.default.removeItem(at: pickedFile)
        }
        pickedFile = nil
    }

    /// User-facing text; never echoes file contents.
    static func describe(_ error: Error) -> String {
        guard let error = error as? StatementImportError else {
            return "Ocorreu um erro inesperado. Tente novamente."
        }
        switch error {
        case .unsupportedFormat:
            return "Use um arquivo .ofx, .qfx, .csv ou .pdf."
        case .fileTooLarge(let maxBytes):
            return "O arquivo passa de \(maxBytes / 1_048_576) MB. Exporte um período menor."
        case .tooManyTransactions(let max):
            return "O arquivo tem mais de \(max) lançamentos. Exporte um período menor."
        case .emptyFile:
            return "O arquivo está vazio."
        case .unreadableEncoding:
            return "Não foi possível ler a codificação do arquivo."
        case .binaryFile:
            return "O arquivo não parece ser um extrato em texto (pode estar corrompido)."
        case .missingColumns:
            return "Não foi possível identificar as colunas de data, descrição e valor no cabeçalho do CSV."
        case .invalidRow(let line, let field):
            let what: String
            switch field {
            case .date: what = "data inválida"
            case .amount: what = "valor inválido"
            case .quotes: what = "aspas não fechadas"
            case .columnCount: what = "colunas faltando"
            case .missingTag: what = "campo obrigatório ausente"
            }
            return "Lançamento \(line): \(what)."
        case .dateOutOfRange(let line):
            return "Lançamento \(line): data fora do intervalo aceito (2000 até daqui a um ano)."
        case .unsupportedCurrency(let code):
            return "Moeda não suportada: \(code). Importe um extrato em BRL."
        case .multipleAccounts:
            return "O arquivo tem lançamentos de mais de uma conta. Exporte um extrato por conta."
        case .noMonth:
            return "Não foi possível identificar o mês do extrato."
        case .storeUnavailable:
            return "Os dados do app ainda não estão disponíveis. Desbloqueie o aparelho e tente de novo."
        case .accountUnavailable:
            return AccountStatusView.unreadable
        case .protectedPDF:
            return "O PDF tem senha. Salve uma cópia sem senha e tente de novo."
        case .unsupportedPDF:
            return "Ainda não sei ler este PDF. Por enquanto, só a fatura do cartão Itaú; para os outros, use OFX ou CSV."
        }
    }
}

extension StatementImportCoordinator: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        pickedFile = url
        controller.dismiss(animated: true) { [weak self] in
            self?.presentFlow(for: url)
        }
    }
}

extension StatementImportCoordinator: UIAdaptivePresentationControllerDelegate {
    /// Swipe-down on the sheet (disabled while the importer is running).
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        discardPickedFile()
    }
}
