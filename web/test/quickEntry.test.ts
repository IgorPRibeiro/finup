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

const cents = (text: string) => {
  const entry = quickEntry(text, categories)
  return entry && ('ambiguous' in entry ? 'ambiguous' : entry.cents)
}

test('o valor é o número ligado a dinheiro, não o primeiro da frase', () => {
  const cases: [string, number][] = [
    ['comprei 2 cafés por 15 reais', -1_500], ['paguei 3 cervejas R$ 42,50 no bar', -4_250],
    ['dia 10 paguei 200 reais de luz', -20_000], ['gastei 2 reais em 3 balas', -200], ['paguei 1 real', -100],
    ['2 pizzas, 80 contos', -8_000], ['1 conto no dia 5', -100], ['r$30 em 2 ingressos', -3_000],
    ['dia 5 recebi 3 mil de salário', 300_000], ['R$ 2 mil no dia 10', -200_000], ['R$ 15 reais 2 cafés', -1_500],
  ]
  for (const [text, expected] of cases) assert.equal(cents(text), expected, text)
  assert.deepEqual(quickEntry('dia 10 paguei 200 reais de luz', categories), { cents: -20_000, categoryId: 'contas', name: 'Luz' })
})

test('mais de um número possível não é adivinhado', () => {
  for (const text of ['comprei 2 cafés por 15', 'dia 10 paguei 200 de luz', '10 reais de uber e 20 reais de café', 'paguei 45 dia 10/11', 'gastei 3 realmente 4']) {
    assert.deepEqual(quickEntry(text, categories), { ambiguous: true }, text)
  }
  assert.equal(cents('gastei 45 no uber'), -4_500)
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

test('guess com texto de extrato: sem acento e sem casar dentro de outra palavra', () => {
  const cases: [string, string][] = [
    ['IMPOSTO DE RENDA', 'outros'], ['CONTA DE AGUA', 'contas'], ['CAFE', 'alim'], ['ALMOCO', 'alim'], ['METRO SP', 'transp'],
    ['SHOWROOM', 'outros'], ['CAFETERIA CENTRAL', 'alim'], ['POSTO SHELL', 'transp'], ['ONIBUS', 'transp'], ['TAXI', 'transp'],
    ['FARMACIA', 'saude'], ['Farmácia', 'saude'], ['CONSULTA MEDICA', 'saude'], ['MEDICAO DE OBRA', 'outros'],
    ['LUZ', 'contas'], ['LUZIA SILVA', 'outros'], ['JAGUAR', 'outros'], ['UBERLANDIA', 'outros'], ['UBERTRIP', 'transp'],
    ['SUPERMERCADO', 'alim'], ['BAR DO ZE', 'lazer'], ['ZANZIBAR', 'outros'], ['SHOWS', 'lazer'], ['COMPROVANTE', 'outros'],
    ['CONDOMINIO', 'moradia'], ['COMPRAS', 'compras'],
  ]
  for (const [text, expected] of cases) assert.equal(guess(text, 'gasto', categories), expected, text)
  assert.equal(guess('SALARIO', 'receita', categories), 'salario')
})
