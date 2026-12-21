//
//  BankList.swift
//  finup
//

import Foundation

/// Banks the user wants in the pickers. `saved == nil`: never edited, so the
/// imported banks (or the suggestions) are shown. Names are part of the dedupe
/// keys, so the imported spelling always wins and `|` is refused.
@MainActor
@Observable
final class BankList {
    static let shared = BankList()

    private(set) var saved: [String]?
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "myBanks"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.stringArray(forKey: Self.key)
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    func banks(known: [String]) -> [String] {
        if let saved { return saved }
        var result: [String] = []
        for name in known where !result.contains(where: { Self.same($0, name) }) { result.append(name) }
        if result.isEmpty { result = StatementImportFlow.suggestedBanks }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func available(known: [String]) -> [String] {
        let mine = banks(known: known)
        return StatementImportFlow.bankOptions(known: known).filter { name in !mine.contains { Self.same($0, name) } }
    }

    @discardableResult
    func add(_ name: String, known: [String]) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("|") else { return false }
        var list = banks(known: known)
        guard !list.contains(where: { Self.same($0, name) }) else { return false }
        list.append(StatementImportFlow.bankOptions(known: known).first { Self.same($0, name) } ?? name)
        save(list)
        return true
    }

    func remove(at offsets: IndexSet, known: [String]) {
        var list = banks(known: known)
        list.remove(atOffsets: offsets)
        save(list)
    }

    func move(from source: IndexSet, to destination: Int, known: [String]) {
        var list = banks(known: known)
        list.move(fromOffsets: source, toOffset: destination)
        save(list)
    }

    /// After a successful import: a bank created with "Outro banco…" joins an edited list.
    func imported(_ name: String) {
        guard let saved, !saved.contains(name) else { return }
        save(saved + [name])
    }

    private func save(_ list: [String]) {
        saved = list
        defaults.set(list, forKey: Self.key)
    }
}
