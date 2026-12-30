//
//  AccountModels.swift
//  finup
//
//  The API contract (PLANO.md, "Contrato da API"): money in signed cents,
//  dates as "YYYY-MM-DD".
//

import Foundation

struct AccountBank: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case checking = "Conta corrente", digital = "Conta digital", savings = "Poupança"
        case card = "Cartão de crédito", cash = "Dinheiro"
    }

    let id: String
    var name: String
    var type: Kind
    var color: String
    var initialCents: Int
    var main: Bool
}

struct AccountCategory: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case spending = "gasto", income = "receita", both = "ambos" }

    let id: String
    var name: String
    var icon: String
    var color: String
    var kind: Kind
}

struct AccountTransaction: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable { case manual = "Manual", imported = "Importado" }

    let id: String
    var date: String
    var name: String
    var categoryId: String
    var bankId: String
    var cents: Int
    var source: Source
    var isTransfer: Bool
    var transferSetByUser: Bool
    var dedupeKey: String?

    /// By hand: the API requires every key, and the synthesized
    /// `encodeIfPresent` would drop a nil `dedupeKey` (400).
    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(date, forKey: .date)
        try values.encode(name, forKey: .name)
        try values.encode(categoryId, forKey: .categoryId)
        try values.encode(bankId, forKey: .bankId)
        try values.encode(cents, forKey: .cents)
        try values.encode(source, forKey: .source)
        try values.encode(isTransfer, forKey: .isTransfer)
        try values.encode(transferSetByUser, forKey: .transferSetByUser)
        try values.encode(dedupeKey, forKey: .dedupeKey)
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, name, categoryId, bankId, cents, source, isTransfer, transferSetByUser, dedupeKey
    }
}

struct AccountSettings: Codable, Equatable, Sendable {
    /// 0 = not set.
    var dailyLimitCents: Int
    var monthBudgetCents: Int
}

struct AccountState: Codable, Equatable, Sendable {
    var banks: [AccountBank]
    var categories: [AccountCategory]
    var transactions: [AccountTransaction]
    var settings: AccountSettings
}
