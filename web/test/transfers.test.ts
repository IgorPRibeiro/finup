// Casos de finupTests/TransferMatcherTests.swift. Dados sintéticos.
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { isBillPayment, isRefund, transferChanges, transferIds, type Candidate } from '../src/lib/transfers.ts'
import { bank, state, tx } from './fixtures.ts'

const c = (id: string, date: string, cents: number, source: string, description = 'PIX', isCard = false): Candidate =>
  ({ id, date, cents, source, description, isCard })
const marked = (...list: Candidate[]) => [...transferIds(list)].sort()

test('par em contas diferentes com até 2 dias é marcado, inclusive virando o mês', () => {
  assert.deepEqual(marked(c('1', '2026-11-10', -500, 'a'), c('2', '2026-11-12', 500, 'b')), ['1', '2'])
  assert.deepEqual(marked(c('1', '2026-01-31', -80, 'a'), c('2', '2026-02-01', 80, 'b')), ['1', '2'])
})

test('mesma conta, sem par, longe demais ou mesmo sinal não marca', () => {
  assert.deepEqual(marked(c('1', '2026-11-10', -500, 'a'), c('2', '2026-11-10', 500, 'a')), [])
  assert.deepEqual(marked(c('1', '2026-11-10', -500, 'a')), [])
  assert.deepEqual(marked(c('1', '2026-11-10', -500, 'a'), c('2', '2026-11-13', 500, 'b')), [])
  assert.deepEqual(marked(c('1', '2026-11-10', -500, 'a'), c('2', '2026-11-10', -500, 'b')), [])
  assert.deepEqual(marked(c('1', '2026-11-10', 0, 'a'), c('2', '2026-11-10', 0, 'b')), [])
})

test('cada lançamento entra em um par só', () => {
  assert.equal(marked(c('1', '2026-11-10', -100, 'a'), c('2', '2026-11-10', 100, 'b'), c('3', '2026-11-11', 100, 'c')).length, 2)
})

test('débito de fatura sozinho é marcado; crédito em conta não', () => {
  assert.deepEqual(marked(c('1', '2026-11-10', -900, 'a', 'Pagto Fatura Cartão')), ['1'])
  assert.deepEqual(marked(c('1', '2026-11-10', 900, 'a', 'PAGAMENTO FATURA')), [])
})

test('textos de fatura ignoram acento, pontuação e DE/DA/DO', () => {
  for (const text of ['pagamento cartao', 'Pagamento de fatura', 'PGTO. DA FATURA', 'Pagamento do cartão', 'PAG*FATURA', 'Fatura do Cartão']) {
    assert.ok(isBillPayment(text), text)
  }
  assert.equal(isBillPayment('Pagamento cartão de débito'), false)
})

test('conta mais fatura: só o par do pagamento sai', () => {
  assert.deepEqual(marked(
    c('1', '2026-11-05', 500_000, 'conta', 'SALARIO'), c('2', '2026-11-06', -30_000, 'conta', 'MERCADO'),
    c('3', '2026-11-10', -90_000, 'conta', 'PAGTO FATURA'),
    c('4', '2026-11-03', -60_000, 'cartao', 'LOJA', true), c('5', '2026-11-04', -30_000, 'cartao', 'FARMACIA', true),
    c('6', '2026-11-11', 90_000, 'cartao', 'PAGAMENTO RECEBIDO', true),
  ), ['3', '6'])
})

test('compra no cartão nunca pareia nem é pagamento de fatura', () => {
  assert.deepEqual(marked(
    c('1', '2026-11-10', -50, 'cartao', 'LOJA', true), c('2', '2026-11-10', 50, 'conta', 'PIX RECEBIDO'),
    c('3', '2026-11-10', -70, 'cartao', 'PAGAMENTO FATURA', true),
  ), [])
})

test('estorno nunca pareia', () => {
  assert.deepEqual(marked(
    c('1', '2026-11-10', -50, 'a'), c('2', '2026-11-10', 50, 'b', 'Reembolso'),
    c('3', '2026-11-10', -60, 'a'), c('4', '2026-11-10', 60, 'cartao', 'Estorno loja', true),
  ), [])
})

test('crédito no cartão sem palavra de estorno pareia com o débito da fatura', () => {
  assert.deepEqual(marked(
    c('1', '2026-11-10', -900, 'conta', 'Pagamento de fatura'), c('2', '2026-11-10', 900, 'cartao', 'Crédito automático', true),
  ), ['1', '2'])
})

test('pagamento recebido no cartão é marcado sozinho; pagamento estornado é estorno', () => {
  for (const text of ['Pagamento recebido', 'PAGTO EFETUADO', 'Pagamento de fatura']) {
    assert.deepEqual(marked(c('1', '2026-11-10', 900, 'cartao', text, true)), ['1'], text)
  }
  assert.deepEqual(marked(c('1', '2026-11-10', 900, 'cartao', 'Estorno pagamento recebido', true)), [])
  assert.equal(isRefund(900, 'Estorno pagamento', true), true)
  assert.equal(isRefund(-900, 'Estorno', true), false)
  assert.equal(isRefund(900, 'Loja', true), true)
  assert.equal(isRefund(900, 'Loja', false), false)
  assert.equal(isRefund(900, 'Pagamento recebido', true), false)
})

const two = () => ({ ...state(), banks: [bank('b1'), bank('b2'), { ...bank('card'), type: 'Cartão de crédito' as const }] })
const imported = (id: string, patch: Parameters<typeof tx>[1]) => tx(id, { source: 'Importado', ...patch })
const flags = (s: ReturnType<typeof state>) => transferChanges(s).map((t) => [t.id, t.isTransfer])

test('transferChanges devolve só o que muda, inclusive desmarcando', () => {
  const s = two()
  s.transactions = [
    imported('out', { cents: -8_000, bankId: 'b1' }),
    imported('in', { cents: 8_000, bankId: 'b2' }),
    imported('stale', { cents: -123, isTransfer: true }),
    imported('same', { cents: -90_000, name: 'PAGTO FATURA', isTransfer: true }),
    imported('buy', { cents: -500, bankId: 'card', name: 'PAGAMENTO FATURA' }),
  ]
  assert.deepEqual(flags(s), [['out', true], ['in', true], ['stale', false]])
})

test('escolhas à mão não mudam nem servem de par', () => {
  const s = two()
  s.transactions = [
    imported('unmarked', { cents: -8_000, transferSetByUser: true }),
    imported('pair', { cents: 8_000, bankId: 'b2' }),
    imported('byHand', { cents: -3_000, isTransfer: true, transferSetByUser: true }),
  ]
  assert.deepEqual(flags(s), [])
})

test('lançamento manual fica fora da detecção, como a voz no iOS', () => {
  const s = two()
  s.transactions = [tx('typed', { cents: -5_000 }), imported('credit', { cents: 5_000, bankId: 'b2' })]
  assert.deepEqual(flags(s), [])
})
