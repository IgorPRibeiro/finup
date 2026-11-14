//
//  ViewController.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 22/06/25.
//

import UIKit
import CoreData
import SwiftUI


class HomeViewController: UIViewController {
    @IBOutlet weak var table: UITableView!
    @IBOutlet weak var headerStack: UIStackView!
    let margins = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
    let cellSpacingHeight: CGFloat = 2
    private var importCoordinator: StatementImportCoordinator?

    private var data: [ImportedTransaction] = []
    private let dashboard = UIHostingController(rootView: HomeDashboardView(movements: []))

    override func viewDidLoad() {
        super.viewDidLoad()
        table.dataSource = self
        table.delegate = self
        addChild(dashboard)
        dashboard.view.backgroundColor = .clear
        table.tableHeaderView = dashboard.view
        dashboard.didMove(toParent: self)
        setUpImportButton()
        NotificationCenter.default.addObserver(self, selector: #selector(loadTransactions), name: .init("StatementImported"), object: nil)
        loadTransactions()
    }

    @objc private func loadTransactions() {
        guard let appDelegate = UIApplication.shared.delegate as? AppDelegate else { return }
        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        do {
            data = try appDelegate.persistentContainer.viewContext.fetch(request)
            dashboard.rootView = HomeDashboardView(movements: data.compactMap { transaction in
                transaction.date.map { ($0, transaction.amount?.decimalValue ?? 0) }
            })
            table.reloadData()
            view.setNeedsLayout()
        } catch {
            let alert = UIAlertController(title: "Não foi possível carregar o extrato", message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = table.bounds.width
        let height = dashboard.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
        guard dashboard.view.frame.size != CGSize(width: width, height: height) else { return }
        dashboard.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        table.tableHeaderView = dashboard.view
    }

    private func money(_ value: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.currencyCode = "BRL"
        return formatter.string(from: value as NSDecimalNumber) ?? "—"
    }

    /// Entry point for the first milestone: import and review one month of
    /// movements from a bank statement (OFX/CSV), with local persistence and
    /// duplicate protection.
    private func setUpImportButton() {
        let button = UIButton(type: .system)
        button.setTitle("Importar extrato", for: .normal)
        button.addTarget(self, action: #selector(importButtonTapped), for: .touchUpInside)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        headerStack.addArrangedSubview(button)
    }

    @objc private func importButtonTapped() {
        guard let appDelegate = UIApplication.shared.delegate as? AppDelegate else { return }
        let coordinator = StatementImportCoordinator(
            presenter: self,
            context: appDelegate.persistentContainer.viewContext
        )
        importCoordinator = coordinator
        coordinator.start()
    }
}

//MARK: - Table View Methods
extension HomeViewController: UITableViewDelegate, UITableViewDataSource {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return 1
    }
    
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        return cellSpacingHeight
    }
    
    private func configure(_ cell: HomeTableViewCell, with transaction: ImportedTransaction) {
        cell.iconImageViewL.image = UIImage(named: "market")
        cell.titleLabelL.text = transaction.transactionDescription
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "dd/MM/yyyy"
        let date = transaction.date.map { formatter.string(from: $0) } ?? "Data desconhecida"
        cell.subtitleLabelL.text = date + " · " + (transaction.bankName ?? "Banco desconhecido") + " · " + (transaction.accountLabel ?? "")
        cell.valueLabelL.text = transaction.amount.map { money($0.decimalValue) } ?? "—"
        cell.subIconImageViewL.image = UIImage(named: "wallet")
        cell.layer.cornerRadius = 12
        cell.layer.masksToBounds = true
        cell.contentView.layer.masksToBounds = true
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let transaction = data[indexPath.section]
        guard let cell = tableView.dequeueReusableCell(withIdentifier: "cellHome", for: indexPath) as? HomeTableViewCell else {
            return UITableViewCell()
        }

        configure(cell, with: transaction)
        
        return cell
    }
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
     
        cell.contentView.layoutMargins = margins
        cell.contentView.backgroundColor = .clear
    }
    
    func numberOfSections(in tableView: UITableView) -> Int {
        return data.count
    }
    
    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        return 74
    }
    
    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        let headerView = UIView()
        headerView.backgroundColor = .clear
        return headerView
    }
}
