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

/// One `POST /v1/changes`; empty groups are left out of the body.
struct AccountChanges: Encodable, Equatable, Sendable {
    struct Put: Equatable, Sendable {
        var banks: [AccountBank] = []
        var categories: [AccountCategory] = []
        var transactions: [AccountTransaction] = []
    }

    /// Ids to remove.
    struct Delete: Equatable, Sendable {
        var banks: [String] = []
        var categories: [String] = []
        var transactions: [String] = []
    }

    var put = Put()
    var delete = Delete()
    var settings: AccountSettings?

    var isEmpty: Bool { put == Put() && delete == Delete() && settings == nil }

    /// The body as it is sent (and measured against the API's size limit).
    func body() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes // like JSON.stringify
        return try encoder.encode(self)
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        if put != Put() {
            var group = values.nestedContainer(keyedBy: Kind.self, forKey: .put)
            if !put.banks.isEmpty { try group.encode(put.banks, forKey: .banks) }
            if !put.categories.isEmpty { try group.encode(put.categories, forKey: .categories) }
            if !put.transactions.isEmpty { try group.encode(put.transactions, forKey: .transactions) }
        }
        if delete != Delete() {
            var group = values.nestedContainer(keyedBy: Kind.self, forKey: .delete)
            if !delete.banks.isEmpty { try group.encode(delete.banks, forKey: .banks) }
            if !delete.categories.isEmpty { try group.encode(delete.categories, forKey: .categories) }
            if !delete.transactions.isEmpty { try group.encode(delete.transactions, forKey: .transactions) }
        }
        try values.encodeIfPresent(settings, forKey: .settings)
    }

    private enum CodingKeys: String, CodingKey { case put, delete, settings }
    private enum Kind: String, CodingKey { case banks, categories, transactions }
}
