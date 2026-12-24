import assert from 'node:assert/strict'
import { test } from 'node:test'
import { guess, parseCents, quickEntry } from '../src/lib/quickEntry.ts'
import type { Category } from '../src/lib/types.ts'

const cat = (id: string, name: string, kind: Category['kind'] = 'gasto'): Category => ({ id, name, kind, icon: 'dots', color: '#AEAEB2' })
const categories = [
  cat('alim', 'Alimentação'), cat('transp', 'Transporte'), cat('moradia', 'Moradia'), cat('contas', 'Contas'),
  cat('saude', 'Saúde'), cat('lazer', 'Lazer'), cat('compras', 'Compras'), cat('salario', 'Salário', 'receita'),
  cat('freela', 'Freelance', 'receita'), cat('outros', 'Outros', 'ambos'),
]

test('parseCents lê os formatos digitados sem erro de ponto flutuante', () => {
  const cases: [string, number][] = [
    ['1.234,56', 123_456], ['45,9', 4_590], ['45', 4_500], ['1.234', 123_400], ['1.234.567', 123_456_700],
    ['45.9', 4_590], ['1234,56', 123_456], ['0,07', 7], ['1,005', 101], ['8,29', 829], ['-12,30', -1_230],
    ['−12,30', -1_230], ['R$ 1.000,00', 100_000], ['  45,  ', 4_500], [',5', 50], ['0', 0],
  ]
  for (const [text, cents] of cases) assert.equal(parseCents(text), cents, text)
})

test('parseCents recusa o que não é um valor', () => {
  for (const text of ['', '  ', 'R$', 'abc', '12a', '1,2,3', '1.2.3', '--1', '.', ',', '1 0', '9'.repeat(20)]) {
    assert.equal(parseCents(text), null, text)
  }
})

test('lançamento por texto: valor, tipo, categoria e nome', () => {
  assert.deepEqual(quickEntry('gastei 45 reais de Uber', categories), { cents: -4_500, categoryId: 'transp', name: 'Uber' })
  assert.deepEqual(quickEntry('paguei R$ 1.234,56 no mercado', categories), { cents: -123_456, categoryId: 'alim', name: 'Mercado' })
  assert.deepEqual(quickEntry('recebi 2 mil de salário', categories), { cents: 200_000, categoryId: 'salario', name: 'Salário' })
  assert.deepEqual(quickEntry('1,5 mil aluguel', categories), { cents: -150_000, categoryId: 'moradia', name: 'Moradia' })
  assert.deepEqual(quickEntry('padaria 12,50.', categories), { cents: -1_250, categoryId: 'alim', name: 'Alimentação' })
  assert.deepEqual(quickEntry('99 reais na padaria', categories), { cents: -9_900, categoryId: 'alim', name: 'Padaria' })
})

test('sem valor (ou zero) devolve null', () => {
  for (const text of ['gastei no mercado', 'gastei 0 reais', '']) assert.equal(quickEntry(text, categories), null, text)
})

test('guess respeita o tipo, a categoria existente e cai em outros', () => {
  assert.equal(guess('UBER *TRIP', 'gasto', categories), 'transp')
  assert.equal(guess('99 corrida', 'gasto', categories), 'transp')
  assert.equal(guess('LOJA 1.299', 'gasto', categories), 'compras')
  assert.equal(guess('salario', 'gasto', categories), 'outros')
  assert.equal(guess('uber', 'gasto', categories.filter((c) => c.id !== 'transp')), 'outros')
  assert.equal(guess('xyz', 'receita', categories), 'outros')
})
