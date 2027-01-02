import { transferChanges } from './transfers.ts'
import type { Bank, Changes, State } from './types.ts'

const KINDS = ['banks', 'categories', 'transactions', 'shopping'] as const
type Item = { id: string }

/** Monta um Changes só com o que tem conteúdo. */
function build(put: Record<string, Item[]>, del: Record<string, string[]>, settings?: State['settings']): Changes {
  const out: Changes = {}
  if (Object.keys(put).length) out.put = put as Changes['put']
  if (Object.keys(del).length) out.delete = del
  if (settings) out.settings = settings
  return out
}

export function apply(state: State, changes: Changes): State {
  const next: Record<string, unknown> = { ...state, settings: changes.settings ?? state.settings }
  for (const kind of KINDS) {
    const put = new Map<string, Item>((changes.put?.[kind] ?? []).map((item) => [item.id, item]))
    const gone = new Set(changes.delete?.[kind])
    if (!put.size && !gone.size) continue
    const list = (state[kind] as Item[]).filter((item) => !gone.has(item.id)).map((item) => {
      const replacement = put.get(item.id)
      put.delete(item.id)
      return replacement ?? item
    })
    next[kind] = [...list, ...put.values()]
  }
  return next as State
}

/** A mudança que desfaz `changes`, calculada sobre o estado anterior a ela. */
export function invert(state: State, changes: Changes): Changes {
  const put: Record<string, Item[]> = {}
  const del: Record<string, string[]> = {}
  for (const kind of KINDS) {
    const before = new Map<string, Item>((state[kind] as Item[]).map((item) => [item.id, item]))
    for (const { id } of changes.put?.[kind] ?? []) {
      const old = before.get(id)
      if (old) (put[kind] ??= []).push(old)
      else (del[kind] ??= []).push(id)
    }
    for (const id of changes.delete?.[kind] ?? []) {
      const old = before.get(id)
      if (old) (put[kind] ??= []).push(old)
    }
  }
  return build(put, del, changes.settings && state.settings)
}

/** Tira os lançamentos que o servidor recusou por `dedupeKey` repetida. */
export function withoutSkipped(changes: Changes, skipped: string[]): Changes {
  if (!skipped.length || !changes.put?.transactions) return changes
  const drop = new Set(skipped)
  return { ...changes, put: { ...changes.put, transactions: changes.put.transactions.filter((t) => !drop.has(t.id)) } }
}

export const bankBalance = (state: State, bankId: string): number =>
  state.transactions.reduce(
    (sum, t) => (t.bankId === bankId ? sum + t.cents : sum),
    state.banks.find((b) => b.id === bankId)?.initialCents ?? 0,
  )

const MAX_TRANSACTIONS = 5_000 // teto da API por chamada

/**
 * A gravação de um banco. Entrar ou sair de "Cartão de crédito" muda o que é fatura e
 * estorno, então as marcas de transferência vão junto. `null` se passar do teto.
 */
export function bankChanges(state: State, bank: Bank): Changes | null {
  const changes: Changes = { put: { banks: [bank] } }
  const old = state.banks.find((b) => b.id === bank.id)
  if (!old || (old.type === 'Cartão de crédito') === (bank.type === 'Cartão de crédito')) return changes
  const marks = transferChanges(apply(state, changes))
  if (marks.length > MAX_TRANSACTIONS) return null
  return marks.length ? { put: { banks: [bank], transactions: marks } } : changes
}
