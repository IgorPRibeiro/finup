// Conta feita à mão. Dados sintéticos.
import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  cumulative, dailySpent, daysInMonth, monthSummary, spentByCategory, spentOn, suggestedDailyLimit, weekSpent,
} from '../src/lib/summary.ts'
import { bank, state, tx } from './fixtures.ts'

// 2026-11-14 é um sábado; a semana começa no domingo, dia 8.
const TODAY = '2026-11-14'
const sample = () => ({
  ...state(),
  banks: [bank('b1'), { ...bank('card'), type: 'Cartão de crédito' as const }],
  transactions: [
    tx('prev', { date: '2026-10-30', cents: -10_000 }),
    tx('salary', { date: '2026-11-05', cents: 500_000, categoryId: 'salario' }),
    tx('sat', { date: '2026-11-07', cents: -700, categoryId: 'alim' }),
    tx('sun', { date: '2026-11-08', cents: -1_000, categoryId: 'alim' }),
    tx('rent', { date: '2026-11-10', cents: -180_000, categoryId: 'moradia' }),
    tx('buy', { date: '2026-11-13', cents: -10_000, categoryId: 'alim', bankId: 'card' }),
    tx('refund', { date: '2026-11-14', cents: 3_000, categoryId: 'alim', bankId: 'card', name: 'Loja' }),
    tx('today', { date: '2026-11-14', cents: -2_550, categoryId: 'transp' }),
    tx('moved', { date: '2026-11-14', cents: -99_999, isTransfer: true }),
    tx('next', { date: '2026-12-01', cents: -999 }),
  ],
  settings: { dailyLimitCents: 25_000, monthBudgetCents: 400_000 },
})
const SPENT = 700 + 1_000 + 180_000 + 10_000 - 3_000 + 2_550

test('mês: transferência fora, estorno abate o gasto e não vira receita', () => {
  assert.deepEqual(monthSummary(sample(), '2026-11'), { incomeCents: 500_000, spentCents: SPENT, balanceCents: 500_000 - SPENT })
})

test('hoje e semana começando no domingo', () => {
  assert.equal(spentOn(sample(), TODAY), 2_550 - 3_000)
  assert.equal(weekSpent(sample(), TODAY), SPENT - 700)
  assert.equal(weekSpent(sample(), '2026-11-08'), SPENT - 700)
  assert.equal(weekSpent(sample(), '2026-11-07'), 700)
})

test('por dia e acumulado usam o tamanho real do mês', () => {
  assert.deepEqual([daysInMonth('2026-11'), daysInMonth('2026-12'), daysInMonth('2026-02'), daysInMonth('2028-02')], [30, 31, 28, 29])
  const daily = dailySpent(sample(), '2026-11')
  assert.equal(daily.length, 30)
  assert.deepEqual([daily[6], daily[7], daily[13]], [700, 1_000, -450])
  assert.equal(cumulative(daily)[29], SPENT)
  assert.deepEqual(cumulative([1, 0, 2]), [1, 1, 3])
})

test('por categoria: maior primeiro; categoria que só teve estorno não aparece', () => {
  assert.deepEqual(spentByCategory(sample(), '2026-11'), [
    { categoryId: 'moradia', cents: 180_000 }, { categoryId: 'alim', cents: 8_700 }, { categoryId: 'transp', cents: 2_550 },
  ])
  const onlyRefund = sample()
  onlyRefund.transactions = [tx('r', { date: TODAY, cents: 100, name: 'Estorno' })]
  assert.deepEqual(spentByCategory(onlyRefund, '2026-11'), [])
})

test('sugestão pelos dias restantes, em reais inteiros', () => {
  // (400.000 − 191.250) / 16 = 13.046,875 → R$ 130,00
  assert.deepEqual(suggestedDailyLimit(sample(), TODAY), { cents: 13_000, days: 16 })
})

test('último dia do mês, orçamento estourado, zerado e mês vazio', () => {
  const s = sample()
  assert.deepEqual(suggestedDailyLimit(s, '2026-11-30'), { cents: 208_700, days: 1 })
  assert.equal(suggestedDailyLimit({ ...s, settings: { dailyLimitCents: 0, monthBudgetCents: 100 } }, TODAY)?.cents, 0)
  assert.equal(suggestedDailyLimit({ ...s, settings: { dailyLimitCents: 0, monthBudgetCents: 0 } }, TODAY), null)
  assert.deepEqual(monthSummary(s, '2027-05'), { incomeCents: 0, spentCents: 0, balanceCents: 0 })
  assert.deepEqual(spentByCategory(s, '2027-05'), [])
})
