import assert from 'node:assert/strict'
import { test } from 'node:test'
import { apply, bankBalance, bankChanges, invert, withoutSkipped } from '../src/lib/changes.ts'
import { money } from '../src/lib/format.ts'
import type { State } from '../src/lib/types.ts'
import { bank, state, tx } from './fixtures.ts'

const sorted = (s: ReturnType<typeof state>) => ({
  ...s,
  banks: s.banks.toSorted((a, b) => a.id.localeCompare(b.id)),
  transactions: s.transactions.toSorted((a, b) => a.id.localeCompare(b.id)),
})

test('inverter desfaz criação, edição, exclusão e ajustes na mesma chamada', () => {
  const before = state()
  const changes = {
    put: { banks: [bank('b2')], transactions: [tx('t1', { bankId: 'b2', cents: -999 })] },
    delete: { transactions: ['t2'] },
    settings: { dailyLimitCents: 100, monthBudgetCents: 200 },
  }
  const after = apply(before, changes)
  assert.deepEqual(after.transactions.map((t) => [t.id, t.cents]), [['t1', -999]])
  assert.deepEqual(sorted(apply(after, invert(before, changes))), sorted(before))
})

test('lançamento recusado por dedupeKey não entra no estado confirmado', () => {
  const changes = { put: { transactions: [tx('t8'), tx('t9')] } }
  assert.deepEqual(apply(state(), withoutSkipped(changes, ['t9'])).transactions.map((t) => t.id), ['t1', 't2', 't8'])
})

test('saldo soma o saldo inicial e os lançamentos do banco', () => {
  assert.equal(bankBalance(state(), 'b1'), 10_000 - 1_000 + 5_000)
  assert.equal(money(-123456).replace(/\s/g, ' '), '−R$ 1.234,56')
})

test('virar ou deixar de ser cartão remarca a fatura na mesma gravação', () => {
  const payment = tx('p', { name: 'Pagamento recebido', cents: 5_000, source: 'Importado' })
  const manual = tx('m', { name: 'Pagamento recebido', cents: 5_000, source: 'Importado', transferSetByUser: true })
  const before = { ...state(), transactions: [payment, manual] }
  const card = { ...bank('b1'), type: 'Cartão de crédito' as const }

  const changes = bankChanges(before, card)!
  assert.deepEqual(changes.put!.transactions!.map((t) => [t.id, t.isTransfer]), [['p', true]])
  const after = apply(before, changes)
  assert.deepEqual(bankChanges(after, bank('b1'))!.put!.transactions!.map((t) => [t.id, t.isTransfer]), [['p', false]])
  assert.equal(bankChanges(before, { ...bank('b1'), name: 'Outro nome' })!.put!.transactions, undefined)
})

test('remarcar mais de 5.000 lançamentos de uma vez é recusado', () => {
  const many = Array.from({ length: 5_001 }, (_, i) => tx(`p${i}`, { name: 'Pagamento recebido', cents: 5_000, source: 'Importado' }))
  assert.equal(bankChanges({ ...state(), transactions: many }, { ...bank('b1'), type: 'Cartão de crédito' }), null)
})

test('inverter desfaz criar, editar, marcar, excluir e limpar itens de compras', () => {
  const item = (id: string, done = false) => ({ id, name: `Item ${id}`, quantity: '', done })
  const before = { ...state(), shopping: [item('a'), item('b', true), item('c', true)] }
  const byId = (s: State) => s.shopping.toSorted((a, b) => a.id.localeCompare(b.id))
  for (const changes of [
    { put: { shopping: [item('d')] } },
    { put: { shopping: [{ ...item('a'), name: 'Leite', quantity: '2' }] } },
    { put: { shopping: [item('a', true)] } },
    { delete: { shopping: ['a'] } },
    { delete: { shopping: ['b', 'c'] } },
  ]) {
    const after = apply(before, changes)
    assert.notDeepEqual(byId(after), byId(before))
    assert.deepEqual(byId(apply(after, invert(before, changes))), byId(before))
  }
})
