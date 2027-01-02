// Fatura do Itaú em PDF, sobre o mesmo arquivo sintético que o teste do iOS usa.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import * as pdfjs from 'pdfjs-dist/legacy/build/pdf.mjs'
import { ImportError, parseStatement, planImport, readStatement } from '../src/lib/import/index.ts'
import { dateOf, parseItau, type Glyph } from '../src/lib/import/itau.ts'
import { glyphsOf } from '../src/lib/import/pdf.ts'
import { state } from './fixtures.ts'

const TODAY = '2026-12-24'
const file = new Uint8Array(readFileSync(new URL('fatura-itau.pdf', import.meta.url)))
const pages = await glyphsOf(pdfjs, file)
const fails = (code: string) => (error: unknown) => error instanceof ImportError && error.code === code

/** Páginas com uma célula por texto, um glifo por letra, sem vão entre elas. */
const page = (...rows: [x: number, y: number, text: string][]): Glyph[][] => [rows.flatMap(([x, y, text]) =>
  [...text].map((char, i) => ({ char, x: x + i * 3, end: x + i * 3 + 3, y, size: 6 })))]

test('fatura sintética de ponta a ponta', () => {
  const { transactions, account, bill } = parseItau(pages, TODAY)
  assert.deepEqual(transactions.map((t) => [t.date, t.cents, t.description]), [
    ['2025-12-08', 48_000, 'PAGAMENTO EFETUADO'],
    ['2025-12-03', -1_250, 'PADARIA PÃO QUENTE'],
    ['2025-12-03', -1_250, 'PADARIA PÃO QUENTE'],
    ['2025-12-15', -123_456, 'LOJA AURORA 04/10'],
    ['2025-11-30', -9_990, 'CURSO (ONLINE) 02/12'],
    ['2025-12-20', -2_345, 'UBER *TRIP'],
    ['2025-12-22', 5_000, 'LOJA AURORA'],
    ['2025-12-20', -20_000, 'GELADEIRA 11/12'],
    ['2026-01-01', -2_500, 'Mensalidade - Plano do Anuidade Diferenciada'],
    ['2025-12-28', 399, 'ESTORNO ENCARGO'],
  ])
  assert.ok(transactions.every((t) => t.externalId === null))
  assert.deepEqual(account, { bankId: null, branchId: null, accountId: '1234', isCard: true })
  assert.deepEqual(bill, { statedCents: -155_392, readCents: -155_392 })
})

test('chaves de repetido (o iOS compara com as mesmas)', async () => {
  const { rows } = await planImport({ ...state(), transactions: [] }, 'card1', parseItau(pages, TODAY).transactions)
  assert.equal(rows.length, 10)
  assert.equal(rows[2]!.dedupeKey, `${rows[1]!.dedupeKey}#2`)
})

const header: [number, number, string][] = [[10, 90, 'DATA'], [100, 90, 'VALOREMR$'], [10, 80, '01/12'], [40, 80, 'LOJA'], [100, 80, '10,00']]
const emission: [number, number, string] = [10, 120, 'Emissão:01/01/2026']

test('soma que não bate, sem o layout e bytes que não são PDF', async () => {
  const { bill, account } = parseItau(page(emission, [10, 50, 'Totaldoslançamentosatuais'], [200, 50, '30,00'], ...header), TODAY)
  assert.deepEqual(bill, { statedCents: -3_000, readCents: -1_000 })
  assert.equal(account!.accountId, '')
  assert.throws(() => parseItau(page(emission, ...header), TODAY), fails('unsupportedPDF'))
  assert.throws(() => parseItau([[]], TODAY), fails('unsupportedPDF'))
  assert.throws(() => parseItau(page(emission, [10, 50, 'Totaldoslançamentosatuais'], [200, 50, '0,00']), TODAY), fails('emptyFile'))
  await assert.rejects(glyphsOf(pdfjs, new TextEncoder().encode('isto não é PDF')), fails('binaryFile'))
})

test('readStatement: PDF pelo nome, o resto continua em parseStatement', async () => {
  assert.throws(() => parseStatement(file, 'fatura.pdf', TODAY), fails('unsupportedFormat'))
  await assert.rejects(readStatement(new Uint8Array(11 * 1024 * 1024), 'F.PDF', TODAY), fails('fileTooLarge'))
  const csv = new TextEncoder().encode('data,description,amount\n2026-02-03,Loja,-1.00')
  assert.equal((await readStatement(csv, 'a.csv', TODAY)).transactions.length, 1)
})

test('dateOf: virada de ano, parcela e anuidade no próprio mês', () => {
  assert.equal(dateOf(20, 12, '2026-01-01', 1), '2025-12-20')
  assert.equal(dateOf(15, 9, '2026-01-01', 4), '2025-12-15')
  assert.equal(dateOf(31, 10, '2026-01-01', 2), '2025-11-30')
  assert.equal(dateOf(5, 11, '2026-12-01', 3), '2026-11-05')
  assert.equal(dateOf(5, 11, '2026-12-01', 1), '2026-11-05')
  assert.equal(dateOf(29, 2, '2026-01-01', 1), '2024-02-29')
  assert.equal(dateOf(31, 4, '2026-01-01', 1), null)
})
