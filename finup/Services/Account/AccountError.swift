//
//  AccountError.swift
//  finup
//

import Foundation

enum AccountError: Error, Equatable {
    case wrongCredentials, tooManyAttempts, expired, offline, serverDown, wrongAddress, rejected, tooLarge
    /// The Keychain refused to save or remove the session.
    case storage

    var message: String {
        switch self {
        case .wrongCredentials: "E-mail ou senha incorretos."
        case .tooManyAttempts: "Muitas tentativas. Aguarde alguns minutos e tente de novo."
        case .expired: "Sua sessão venceu. Entre de novo."
        case .offline: "Sem internet."
        case .serverDown: "O servidor está fora do ar. Tente de novo em instantes."
        case .wrongAddress: "Este endereço não é de um Finup. Use o endereço do site, não o da API."
        case .rejected: "O servidor recusou o pedido. Atualize o app e tente de novo."
        case .tooLarge: "É coisa demais para enviar de uma vez."
        case .storage: "Não foi possível acessar a sessão guardada neste iPhone. Tente de novo."
        }
    }
}
