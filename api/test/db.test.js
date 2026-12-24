import { test } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { openDatabase, readState, applyChanges, InvalidChange, TooLarge } from '../src/db.js'

const bank = (id, extra) => ({ id, name: `Banco ${id}`, type: 'Conta corrente', color: '#0A84FF', initialCents: 0, main: false, ...extra })
const tx = (id, extra) => ({
  id, date: '2026-01-15', name: 'Mercado', categoryId: 'alim', bankId: 'b1', cents: -1234,
  source: 'Manual', isTransfer: false, transferSetByUser: false, dedupeKey: null, ...extra,
})
const seeded = () => {
  const db = openDatabase(':memory:')
  applyChanges(db, { put: { banks: [bank('b1', { main: true })], transactions: [tx('t1', { dedupeKey: 'k1' })] } })
  return db
}
const rejects = (db, changes, type = InvalidChange) => {
  const before = readState(db)
  assert.throws(() => applyChanges(db, changes), type, JSON.stringify(changes)?.slice(0, 200))
  assert.deepEqual(readState(db), before, 'nada pode ter sido gravado')
}

test('banco de dados novo: 11 categorias, nenhum banco', () => {
  const state = readState(openDatabase(':memory:'))
  assert.deepEqual(state.categories.map((c) => c.id),
    ['alim', 'transp', 'moradia', 'contas', 'saude', 'lazer', 'compras', 'salario', 'freela', 'invest', 'outros'])
  assert.deepEqual(state.banks, [])
  assert.deepEqual(state.transactions, [])
  assert.deepEqual(state.settings, { dailyLimitCents: 0, monthBudgetCents: 0 })
})

test('devolve exatamente o que foi gravado e substitui pelo id', () => {
  const db = seeded()
  const changed = tx('t1', { name: 'Feira', cents: -99, isTransfer: true, transferSetByUser: true, dedupeKey: 'k1' })
  assert.deepEqual(applyChanges(db, { put: { transactions: [changed] }, settings: { dailyLimitCents: 5000, monthBudgetCents: 100000 } }), { skipped: [] })
  const state = readState(db)
  assert.deepEqual(JSON.parse(JSON.stringify(state.transactions)), [changed])
  assert.deepEqual(JSON.parse(JSON.stringify(state.banks)), [bank('b1', { main: true })])
  assert.deepEqual({ ...state.settings }, { dailyLimitCents: 5000, monthBudgetCents: 100000 })
})

test('reabrir o arquivo mantém os dados e não repõe categoria excluída', () => {
  const dir = mkdtempSync(join(tmpdir(), 'finup-'))
  try {
    const path = join(dir, 'sub', 'finup.db')
    const first = openDatabase(path)
    applyChanges(first, { put: { banks: [bank('b1', { main: true })], transactions: [tx('t1')] }, delete: { categories: ['lazer'] } })
    const before = readState(first)
    first.close()
    const second = openDatabase(path)
    assert.deepEqual(readState(second), before)
    second.close()
  } finally {
    rmSync(dir, { recursive: true })
  }
})

test('mudança inválida no meio da chamada não grava nada', () => {
  const db = seeded()
  rejects(db, { put: { transactions: [tx('t2'), tx('t3', { date: '2026-02-30' }), tx('t4')] } })
  rejects(db, { put: { transactions: [tx('t2'), tx('t3', { bankId: 'nao-existe' })] } })
  rejects(db, { put: { transactions: [tx('t2'), tx('t3', { categoryId: 'nao-existe' })] } })
  rejects(db, { delete: { transactions: ['t1'] }, put: { banks: [bank('b2', { main: true })] } })
  rejects(db, { put: { transactions: [tx('t2')] }, settings: { dailyLimitCents: -1, monthBudgetCents: 0 } })
})

test('valida tipos, formatos e campos desconhecidos', () => {
  const db = seeded()
  const bad = [
    null, [], 'x', { extra: 1 }, { put: [] }, { put: { users: [] } }, { put: { banks: {} } },
    { delete: { banks: [1] } }, { delete: { banks: ['a b'] } },
    { settings: { dailyLimitCents: 0 } },
    { put: { banks: [bank('b2', { type: 'Outro' })] } },
    { put: { banks: [bank('b2', { color: 'red' })] } },
    { put: { banks: [bank('b2', { main: 0 })] } },
    { put: { banks: [bank('b2', { extra: true })] } },
    { put: { categories: [{ id: 'x', name: '', icon: 'cart', color: '#000000', kind: 'gasto' }] } },
    ...[
      { id: 'a_b' }, { id: 'a'.repeat(65) }, { cents: 1.5 }, { cents: '1' }, { cents: 2 ** 53 }, { date: '2026-1-1' },
      { name: 'a\0b' }, { name: 'a'.repeat(201) }, { source: 'Voz' }, { dedupeKey: '' }, { dedupeKey: 1 }, { isTransfer: null },
    ].map((extra) => ({ put: { transactions: [tx('t2', extra)] } })),
    { put: { transactions: [(({ name, ...rest }) => rest)(tx('t2'))] } },
  ]
  for (const changes of bad) rejects(db, changes)
})

test('dedupeKey repetida volta em skipped, inclusive dentro da mesma chamada', () => {
  const db = seeded()
  const result = applyChanges(db, {
    put: { transactions: [tx('t2', { dedupeKey: 'k1' }), tx('t3', { dedupeKey: 'k2' }), tx('t4', { dedupeKey: 'k2' }), tx('t5'), tx('t6')] },
  })
  assert.deepEqual(result, { skipped: ['t2', 't4'] })
  assert.deepEqual(readState(db).transactions.map((t) => t.id), ['t1', 't3', 't5', 't6'])
})

test('regravar um lançamento com a própria dedupeKey não é repetição; tomar a de outro é inválido', () => {
  const db = seeded()
  assert.deepEqual(applyChanges(db, { put: { transactions: [tx('t1', { name: 'Novo', dedupeKey: 'k1' })] } }), { skipped: [] })
  assert.equal(readState(db).transactions[0].name, 'Novo')
  applyChanges(db, { put: { transactions: [tx('t2', { dedupeKey: 'k2' })] } })
  rejects(db, { put: { transactions: [tx('t2', { dedupeKey: 'k1' })] } })
})

test('excluir e recriar com a mesma dedupeKey na mesma chamada grava o novo', () => {
  const db = seeded()
  assert.deepEqual(applyChanges(db, { delete: { transactions: ['t1'] }, put: { transactions: [tx('t2', { dedupeKey: 'k1' })] } }), { skipped: [] })
})

test('excluir banco com lançamentos exige movê-los na mesma chamada', () => {
  const db = seeded()
  applyChanges(db, { put: { banks: [bank('b2')] } })
  rejects(db, { delete: { banks: ['b1'] }, put: { banks: [bank('b2', { main: true })] } })
  applyChanges(db, { delete: { banks: ['b1'] }, put: { banks: [bank('b2', { main: true })], transactions: [tx('t1', { bankId: 'b2' })] } })
  assert.deepEqual(readState(db).banks.map((b) => b.id), ['b2'])
})

test('havendo bancos, exatamente um principal; trocar na mesma chamada funciona', () => {
  const db = openDatabase(':memory:')
  rejects(db, { put: { banks: [bank('b1')] } })
  applyChanges(db, { put: { banks: [bank('b1', { main: true })] } })
  rejects(db, { put: { banks: [bank('b2', { main: true })] } })
  applyChanges(db, { put: { banks: [bank('b2', { main: true }), bank('b1')] } })
  assert.deepEqual(readState(db).banks.map((b) => [b.id, b.main]), [['b1', false], ['b2', true]])
  applyChanges(db, { delete: { banks: ['b1', 'b2'] } })
  assert.deepEqual(readState(db).banks, [])
})

test('categoria outros sempre existe; categoria em uso não some', () => {
  const db = seeded()
  rejects(db, { delete: { categories: ['outros'] } })
  rejects(db, { delete: { categories: ['alim'] } })
})

test('mais de 5.000 lançamentos na chamada é grande demais', () => {
  const db = seeded()
  rejects(db, { put: { transactions: Array.from({ length: 5001 }, (_, i) => tx(`n${i}`)) } }, TooLarge)
  rejects(db, { delete: { transactions: Array(5001).fill('t1') } }, TooLarge)
})
