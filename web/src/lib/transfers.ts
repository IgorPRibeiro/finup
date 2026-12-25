// Porte de finup/Services/TransferMatcher.swift: o que não é gasto nem receita
// (transferência entre contas próprias, pagamento de fatura) e o que é estorno.
import type { State, Transaction } from './types.ts'

export type Candidate = {
  id: string
  date: string // YYYY-MM-DD
  cents: number
  source: string // um par exige duas origens diferentes
  description: string
  isCard: boolean
}

const MAX_DAY_GAP = 2

// Comparados com o texto normalizado (sem DE/DA/DO).
const BILL_PAYMENT = ['PAGTO FATURA', 'PGTO FATURA', 'PAGAMENTO FATURA', 'PAG FATURA',
  'PAGTO CARTAO', 'PGTO CARTAO', 'PAGAMENTO CARTAO', 'PAG CARTAO', 'FATURA CARTAO']
const CARD_PAYMENT = ['PAGAMENTO RECEBIDO', 'PAGAMENTO EFETUADO', 'PAGTO', 'PGTO']
const REFUND = ['ESTORNO', 'REEMBOLSO', 'DEVOLUCAO']

/** Sem acento, maiúsculo, pontuação como um espaço, sem DE/DA/DO. */
const normalized = (description: string): string =>
  description.normalize('NFD').replace(/\p{M}/gu, '').toUpperCase()
    .split(/[^\p{L}\p{N}]+/u).filter((word) => word && !['DE', 'DA', 'DO'].includes(word)).join(' ')

const has = (description: string, patterns: string[]): boolean => {
  const text = normalized(description)
  return patterns.some((pattern) => text.includes(pattern))
}

/** Débito em conta que quer dizer "paguei a fatura". */
export const isBillPayment = (description: string): boolean =>
  !has(description, ['CARTAO DEBITO']) && has(description, BILL_PAYMENT)

/** Crédito no cartão que quer dizer "a fatura foi paga"; "estorno pagamento" não é. */
export const isCardPayment = (description: string): boolean =>
  !has(description, REFUND) && (isBillPayment(description) || has(description, CARD_PAYMENT))

/** Dinheiro voltando: abate o gasto. No cartão, todo crédito que não é pagamento. */
export const isRefund = (cents: number, description: string, isCard: boolean): boolean =>
  cents > 0 && (has(description, REFUND) || (isCard && !isCardPayment(description)))

/**
 * Ids a marcar. Primeiro os pares (mesmo valor, sinais opostos, origens
 * diferentes, até 2 dias, um par por lançamento); depois pagamento de fatura
 * sozinho. Compra no cartão e estorno nunca pareiam.
 * ponytail: pareamento guloso por data; trio ambíguo se resolve à mão. O(n²)
 * no pior caso, mas para na janela de dias.
 */
export function transferIds(candidates: Candidate[]): Set<string> {
  const sorted = candidates
    .filter((c) => !(c.isCard && c.cents < 0) && !(c.cents > 0 && has(c.description, REFUND)))
    .map((c) => ({ ...c, day: Date.parse(c.date) / 86_400_000 }))
    .sort((a, b) => a.day - b.day)
  const marked = new Set<string>()
  sorted.forEach((a, i) => {
    if (marked.has(a.id) || a.cents === 0) return
    for (let j = i + 1; j < sorted.length && sorted[j].day - a.day <= MAX_DAY_GAP; j++) {
      const b = sorted[j]
      if (!marked.has(b.id) && b.cents === -a.cents && b.source !== a.source) {
        marked.add(a.id).add(b.id)
        break
      }
    }
  })
  for (const c of sorted) {
    if (c.isCard ? c.cents > 0 && isCardPayment(c.description) : c.cents < 0 && isBillPayment(c.description)) marked.add(c.id)
  }
  return marked
}

export const cardBankIds = (state: State): Set<string> =>
  new Set(state.banks.filter((b) => b.type === 'Cartão de crédito').map((b) => b.id))

/**
 * Só os lançamentos cuja marca muda, já com o novo `isTransfer`. Ficam de fora
 * os marcados à mão e os manuais (no iOS, os por voz também não entram).
 */
export function transferChanges(state: State): Transaction[] {
  const cards = cardBankIds(state)
  const automatic = state.transactions.filter((t) => !t.transferSetByUser && t.source === 'Importado')
  const ids = transferIds(automatic.map((t) =>
    ({ id: t.id, date: t.date, cents: t.cents, source: t.bankId, description: t.name, isCard: cards.has(t.bankId) })))
  return automatic.filter((t) => t.isTransfer !== ids.has(t.id)).map((t) => ({ ...t, isTransfer: !t.isTransfer }))
}
