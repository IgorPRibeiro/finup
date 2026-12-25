// Casos dos testes de parsers, importador e auditoria do iOS. Dados sintéticos.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { test } from 'node:test'
import { importChanges, ImportError, importErrorMessage, parseStatement, planImport, signsLookInverted } from '../src/lib/import/index.ts'
import { apply, invert } from '../src/lib/changes.ts'
import { bank, state } from './fixtures.ts'

const TODAY = '2026-12-24'
const bytes = (text: string) => new TextEncoder().encode(text)
const csv = (body: string, today = TODAY) => parseStatement(bytes(`Data;Descrição;Valor\n${body}`), 'extrato.csv', today)
const ofx = (content: string | Uint8Array) =>
  parseStatement(typeof content === 'string' ? bytes(content) : content, 'extrato.ofx', TODAY)
const stmt = ({ date = '20260203', amount = '-10.00', fitId = 'F1', extra = '' } = {}) =>
  `<STMTTRN>\n<DTPOSTED>${date}\n<TRNAMT>${amount}\n<FITID>${fitId}\n<MEMO>LOJA\n${extra}</STMTTRN>\n`
const doc = (body: string) => `<OFX><CURDEF>BRL\n<BANKTRANLIST>\n${body}</BANKTRANLIST></OFX>`
const fails = (run: () => unknown, code: string, line?: number) =>
  assert.throws(run, (error: unknown) => {
    assert.ok(error instanceof ImportError, String(error))
    assert.deepEqual([error.code, error.line], [code, line])
    return true
  })
const empty = () => ({ ...state(), transactions: [] })

test('CSV brasileiro e inglês', () => {
  const br = csv('03/02/2026;Padaria do bairro;-45,90\r\n05/02/2026;Salário;1.500,00\r\n').transactions
  assert.deepEqual(br, [
    { date: '2026-02-03', cents: -4_590, description: 'Padaria do bairro', externalId: null },
    { date: '2026-02-05', cents: 150_000, description: 'Salário', externalId: null },
  ])
  const en = parseStatement(bytes('date,description,amount,id\n2026-02-03,"Market, downtown",-45.90,X1'), 'A.CSV', TODAY)
  assert.deepEqual(en.transactions, [{ date: '2026-02-03', cents: -4_590, description: 'Market, downtown', externalId: 'X1' }])
})

test('CSV: BOM, aspas escapadas, descrição vazia, linhas em branco antes do cabeçalho', () => {
  assert.equal(parseStatement(bytes('\uFEFFData;Descrição;Valor\n03/02/2026;"Loja ""Centro""";-12,30'), 'a.csv', TODAY).transactions[0].description, 'Loja "Centro"')
  assert.equal(csv('03/02/2026;;-1,00').transactions[0].description, 'Lançamento sem descrição')
  assert.equal(parseStatement(bytes('\n  \nData;Descrição;Valor\n05/02/2026;Loja;-1,00'), 'a.csv', TODAY).transactions.length, 1)
})

test('CSV: erros com código e número da linha', () => {
  fails(() => parseStatement(bytes('col1,col2\na,b'), 'a.csv', TODAY), 'missingColumns')
  fails(() => csv('03/02/2026;Teste;12xyz'), 'invalidAmount', 2)
  fails(() => csv('03/02/2026;"Loja;-12,30'), 'unclosedQuotes', 2)
  fails(() => csv('31/02/2026;Loja;-12,30'), 'invalidDate', 2)
  fails(() => csv('03/02/2026;Loja'), 'columnCount', 2)
  fails(() => parseStatement(bytes('qualquer coisa'), 'a.csv', TODAY), 'missingColumns')
  fails(() => csv(''), 'emptyFile')
  fails(() => parseStatement(new Uint8Array(), 'a.csv', TODAY), 'emptyFile')
  fails(() => parseStatement(bytes('x'), 'a.pdf', TODAY), 'unsupportedFormat')
})

test('CSV: campo com quebra de linha conta as linhas do arquivo', () => {
  assert.equal(csv('05/02/2026;"Loja\nCentro";-1,00').transactions[0].description, 'Loja\nCentro')
  fails(() => csv('05/02/2026;"Loja\nCentro";-1,00\n06/02/2026;SEGREDO;xyz'), 'invalidAmount', 4)
})

test('datas: ano com dois dígitos e intervalo aceito', () => {
  assert.equal(csv('05/02/26;Loja;-1,00').transactions[0].date, '2026-02-05')
  fails(() => csv('05/02/2026;Ok;-1,00\n05/02/0025;Loja;-1,00'), 'dateOutOfRange', 3)
  fails(() => ofx(doc(stmt({ date: '19991231' }))), 'dateOutOfRange', 1)
  assert.equal(csv('25/12/2027;Ok;-1,00').transactions.length, 1) // hoje + 366 dias
  fails(() => csv('26/12/2027;Ok;-1,00'), 'dateOutOfRange', 2)
})

test('valores: até 13 dígitos inteiros e 2 casas', () => {
  assert.equal(csv('05/02/2026;Ok;-1.234.567.890.123,45').transactions[0].cents, -123_456_789_012_345)
  fails(() => csv('05/02/2026;Big;12345678901234,00'), 'invalidAmount', 2)
  fails(() => csv('05/02/2026;Big;1,005'), 'invalidAmount', 2)
  fails(() => ofx(doc(stmt({ amount: '99999999999999.00' }))), 'invalidAmount', 1)
  assert.equal(ofx(doc(stmt({ amount: '-45,9' }))).transactions[0].cents, -4_590)
})

test('mensagens de erro nunca repetem o conteúdo do arquivo', () => {
  for (const body of ['05/02/2026;SEGREDO;xyz', 'SEGREDO;SEGREDO;1,00']) {
    assert.throws(() => csv(body), (error: ImportError) => !/SEGREDO|xyz/.test(`${error.message} ${importErrorMessage(error)}`))
  }
})

test('OFX: blocos, NAME e MEMO, FITID, tags minúsculas', () => {
  const sample = `OFXHEADER:100\nDATA:OFXSGML\n${doc(
    stmt({ date: '20260203120000[-3:BRT]', amount: '-45.90', fitId: 'FIT001' }) +
    '<STMTTRN>\n<DTPOSTED>20260205000000\n<TRNAMT>1500.00\n<FITID>FIT002\n<NAME>SALARIO\n<MEMO>ACME\n</STMTTRN>\n')}`
  const expected = [
    { date: '2026-02-03', cents: -4_590, description: 'LOJA', externalId: 'FIT001' },
    { date: '2026-02-05', cents: 150_000, description: 'SALARIO - ACME', externalId: 'FIT002' },
  ]
  assert.deepEqual(ofx(sample).transactions, expected)
  assert.deepEqual(ofx(sample.toLowerCase()).transactions.map((t) => t.cents), [-4_590, 150_000])
  assert.equal(parseStatement(bytes(sample), 'e.qfx', TODAY).transactions.length, 2)
})

test('OFX: sem lançamentos e sem campo obrigatório', () => {
  fails(() => ofx('<OFX></OFX>'), 'missingTag', 1)
  fails(() => ofx('<STMTTRN>\n<DTPOSTED>20260203000000\n<FITID>F\n<MEMO>SEM VALOR\n</STMTTRN>'), 'missingTag', 1)
  fails(() => ofx('  \n '), 'emptyFile')
})

test('OFX: só BRL, mas a moeda original de compra convertida passa', () => {
  fails(() => ofx('<CURDEF>USD\n' + doc(stmt())), 'unsupportedCurrency')
  fails(() => ofx(doc(stmt({ extra: '<CURRENCY><CURRATE>5.1<CURSYM>USD</CURRENCY>\n' }))), 'unsupportedCurrency')
  assert.equal(ofx(doc(stmt({ extra: '<ORIGCURRENCY><CURRATE>5.1<CURSYM>USD</ORIGCURRENCY>\n' }))).transactions.length, 1)
})

test('OFX: uma conta por arquivo; a outra ponta de transferência não conta', () => {
  const account = '<BANKACCTFROM><BANKID>0341<BRANCHID>1234<ACCTID>98765-4</BANKACCTFROM>\n'
  assert.deepEqual(ofx(doc(account + stmt())).account, { bankId: '0341', branchId: '1234', accountId: '98765-4', isCard: false })
  fails(() => ofx(doc(account + stmt() + '<BANKACCTFROM><BANKID>0341<ACCTID>11111-1</BANKACCTFROM>\n' + stmt())), 'multipleAccounts')
  const transfer = stmt({ extra: '<BANKACCTTO><BANKID>0001<ACCTID>11111-1</BANKACCTTO>\n' })
  assert.equal(ofx(doc(account + transfer)).account?.accountId, '98765-4')
  assert.equal(ofx(doc('<CCACCTFROM><ACCTID>5555</CCACCTFROM>\n' + stmt())).account?.isCard, true)
})

test('codificação: CP1252, ISO-8859-1 declarado, UTF-16 e binário', () => {
  const latin = (text: string) => Uint8Array.from(text, (ch) => ch.charCodeAt(0))
  const cp1252 = latin('Data;Descricao;Valor\n05/02/2026;Caf\xE9 \x96 P\xE3o;-1,00')
  assert.equal(parseStatement(cp1252, 'a.csv', TODAY).transactions[0].description, 'Café – Pão')
  const declared = latin('OFXHEADER:100\nCHARSET:ISO-8859-1\n' + doc(stmt()).replace('LOJA', '\x96'))
  assert.equal(ofx(declared).transactions[0].description, '\u0096')
  const utf16 = new Uint8Array(Buffer.from('\uFEFFData;Descrição;Valor\n05/02/2026;Pão;-1,00', 'utf16le'))
  assert.equal(parseStatement(utf16, 'a.csv', TODAY).transactions[0].description, 'Pão')
  const bigEndian = new Uint8Array(Buffer.from(utf16).swap16())
  assert.equal(parseStatement(bigEndian, 'a.csv', TODAY).transactions[0].description, 'Pão')
  fails(() => csv('05/02/2026;A\0B;-1,00'), 'binaryFile')
})

test('limites de tamanho', () => {
  fails(() => parseStatement(new Uint8Array(10 * 1024 * 1024 + 1), 'a.csv', TODAY), 'fileTooLarge')
  fails(() => ofx('<STMTTRN>'.repeat(5_001)), 'tooManyTransactions')
  fails(() => csv('05/02/2026;x;-1,00\n'.repeat(5_001)), 'tooManyTransactions')
  assert.equal(csv('05/02/2026;x;-1,00\n'.repeat(5_000)).transactions.length, 5_000)
})

const sha = (text: string) => createHash('sha256').update(text).digest('hex')

test('dedupeKey do PLANO.md, com sufixo nos idênticos', async () => {
  const { rows } = await planImport(empty(), 'b1', csv('03/02/2026;  CAFÉ ;-8,00\n03/02/2026;Café;-8,00').transactions)
  const key = `hash:${sha('b1|2026-02-03|-800|café')}`
  assert.deepEqual(rows.map((r) => r.dedupeKey), [key, `${key}#2`])
  const external = await planImport(empty(), 'b1', ofx(doc(stmt({ fitId: 'FIT1' }) + stmt({ fitId: 'x'.repeat(300) }))).transactions)
  assert.deepEqual(external.rows.map((r) => r.dedupeKey), ['ext:b1|FIT1', `ext:b1|sha256:${sha('x'.repeat(300))}`])
})

test('importar duas vezes não duplica; dois cafés entram os dois; outro banco é separado', async () => {
  const file = csv('03/02/2026;Cafe;-8,00\n03/02/2026;Cafe;-8,00').transactions
  const before = { ...empty(), banks: [bank('b1'), bank('b2')] }
  const first = await planImport(before, 'b1', file)
  assert.deepEqual([first.rows.length, first.duplicates], [2, 0])
  const after = apply(before, importChanges(before, first.rows))
  const again = await planImport(after, 'b1', file)
  assert.deepEqual([again.rows.length, again.duplicates], [0, 2])
  assert.equal((await planImport(after, 'b2', file)).rows.length, 2)
  // Com um café já guardado, só o segundo entra.
  const oneStored = { ...after, transactions: after.transactions.slice(0, 1) }
  assert.deepEqual(await planImport(oneStored, 'b1', file).then((p) => [p.rows.length, p.duplicates]), [1, 1])
})

test('FITID repetido no mesmo arquivo é duplicata', async () => {
  const file = ofx(doc(stmt({ fitId: 'SAME' }) + stmt({ fitId: 'SAME' }))).transactions
  const plan = await planImport(empty(), 'b1', file)
  assert.deepEqual([plan.rows.length, plan.duplicates], [1, 1])
})

test('linhas novas seguem o contrato, com categoria sugerida', async () => {
  const s = empty()
  s.categories.push({ id: 'transp', name: 'Transporte', icon: 'car', color: '#64D2FF', kind: 'gasto' })
  const { rows } = await planImport(s, 'b1', csv(`05/02/2026;Uber ${'x'.repeat(300)};-1,00`).transactions)
  const [row] = rows
  assert.match(row.id, /^[A-Za-z0-9-]{36}$/)
  assert.deepEqual({ ...row, id: '', dedupeKey: '', name: row.name.length }, {
    id: '', dedupeKey: '', name: 200, date: '2026-02-05', categoryId: 'transp', bankId: 'b1', cents: -100,
    source: 'Importado', isTransfer: false, transferSetByUser: false,
  })
})

test('importChanges marca transferências, inclusive no lançamento que já existia, e é reversível', async () => {
  let s = { ...empty(), banks: [bank('b1'), bank('b2')] }
  const first = await planImport(s, 'b1', csv('10/11/2026;Pix enviado;-80,00\n10/11/2026;Mercado;-30,00').transactions)
  s = apply(s, importChanges(s, first.rows)) as typeof s
  const second = await planImport(s, 'b2', csv('11/11/2026;Pix recebido;80,00').transactions)
  const changes = importChanges(s, second.rows)
  assert.deepEqual(changes.put?.transactions?.map((t) => [t.name, t.isTransfer]), [['Pix recebido', true], ['Pix enviado', true]])
  assert.deepEqual(apply(apply(s, changes), invert(s, changes)), s)
  assert.deepEqual(importChanges(s, []), {})
})

test('o que não cabe em uma chamada da API é recusado', async () => {
  const rows = (await planImport(empty(), 'b1', csv('05/02/2026;x;-1,00\n'.repeat(5_000)).transactions)).rows
  assert.ok(importChanges(empty(), rows))
  fails(() => importChanges(empty(), [...rows, { ...rows[0], id: 'extra' }]), 'tooManyTransactions')
  fails(() => importChanges(empty(), rows.map((r) => ({ ...r, name: 'ã'.repeat(200) }))), 'tooManyTransactions')
})

const cardState = () => ({ ...empty(), banks: [{ ...bank('b1'), type: 'Cartão de crédito' as const }] })
const invoice = () => csv('03/02/2026;Loja A;50,00\n04/02/2026;Loja B;20,00\n05/02/2026;Loja A;50,00\n06/02/2026;Pagamento recebido;-120,00\n07/02/2026;Estorno Loja B;-20,00').transactions

test('aviso de sinal trocado: só em cartão, ignorando pagamento, estorno e zero', () => {
  assert.equal(signsLookInverted(invoice(), true), true)
  assert.equal(signsLookInverted(invoice(), false), false)
  const lines = (body: string) => signsLookInverted(csv(body).transactions, true)
  assert.equal(lines('03/02/2026;Loja;-50,00\n04/02/2026;Pagamento recebido;50,00\n05/02/2026;Estorno;10,00'), false)
  assert.equal(lines('03/02/2026;Loja A;50,00\n04/02/2026;Loja B;-20,00'), false) // metade não é maioria
  assert.equal(lines('03/02/2026;Loja;50,00\n04/02/2026;Zero;0,00'), true)
  assert.equal(lines('03/02/2026;Pagamento recebido;120,00'), false)
})

test('inverter troca o sinal do arquivo inteiro e mantém a chave do valor original', async () => {
  const state = cardState()
  const normal = await planImport(state, 'b1', invoice())
  const inverted = await planImport(state, 'b1', invoice(), true)
  assert.deepEqual(inverted.rows.map((r) => r.cents), [-5_000, -2_000, -5_000, 12_000, 2_000])
  assert.deepEqual(inverted.rows.map((r) => r.dedupeKey), normal.rows.map((r) => r.dedupeKey))
  // Com o sinal certo, o pagamento da fatura é reconhecido.
  const saved = importChanges(state, inverted.rows).put!.transactions!
  assert.deepEqual(saved.map((t) => t.isTransfer), [false, false, false, true, false])
})

test('reimportar não duplica nem muda o que entrou, em qualquer ordem de inversão', async () => {
  for (const first of [false, true]) {
    const before = cardState()
    const after = apply(before, importChanges(before, (await planImport(before, 'b1', invoice(), first)).rows))
    const again = await planImport(after, 'b1', invoice(), !first)
    assert.deepEqual([again.rows.length, again.duplicates], [0, 5])
    assert.deepEqual(importChanges(after, again.rows), {})
  }
})

test('CSV com a coluna title como descrição', () => {
  const [row] = parseStatement(bytes('date,title,amount\n2026-02-03,Mercado,45.90'), 'fatura.csv', TODAY).transactions
  assert.equal(row!.description, 'Mercado')
})
