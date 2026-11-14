//
//  StatementParser.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import Foundation

enum StatementParsingError: Error, Equatable {
    case emptyFile
    case unreadableEncoding
    case malformedRow(String)
}

/// Turns the raw bytes of a bank statement file into `ParsedTransaction`
/// values. Implementations never touch Core Data or the file system; they
/// only transform data already in memory, which keeps them easy to test.
protocol StatementParser {
    func parse(data: Data) throws -> [ParsedTransaction]
}

enum StatementFileKind {
    case ofx
    case csv

    /// Picks a parser from a file extension (case-insensitive, leading dot optional).
    static func detect(fromFileExtension ext: String) -> StatementFileKind? {
        switch ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) {
        case "ofx", "qfx":
            return .ofx
        case "csv":
            return .csv
        default:
            return nil
        }
    }

    func makeParser() -> StatementParser {
        switch self {
        case .ofx:
            return OFXStatementParser()
        case .csv:
            return CSVStatementParser()
        }
    }
}
