// Dados sintéticos.
import type { Bank, State, Transaction } from '../src/lib/types.ts'

export const bank = (id: string): Bank => ({ id, name: `Banco ${id}`, type: 'Conta corrente', color: '#0A84FF', initialCents: 10_000, main: id === 'b1' })

export const tx = (id: string, patch: Partial<Transaction> = {}): Transaction => ({
  id,
  date: '2026-01-10',
  name: 'Mercado',
  categoryId: 'outros',
  bankId: 'b1',
  cents: -1_000,
  source: 'Manual',
  isTransfer: false,
  transferSetByUser: false,
  dedupeKey: null,
  ...patch,
})

export const state = (): State => ({
  banks: [bank('b1')],
  categories: [{ id: 'outros', name: 'Outros', icon: 'dots', color: '#AEAEB2', kind: 'ambos' }],
  transactions: [tx('t1'), tx('t2', { cents: 5_000 })],
  settings: { dailyLimitCents: 0, monthBudgetCents: 0 },
  shopping: [],
})
