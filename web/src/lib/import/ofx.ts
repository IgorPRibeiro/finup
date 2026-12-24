// Porte de OFXStatementParser.swift. OFX é SGML: tags costumam ficar abertas,
// então os valores são lidos como texto, sem parser de XML.
import {
  amountCents, checkDate, civilDate, decode, ImportError, MAX_TRANSACTIONS, NO_DESCRIPTION,
  type ParsedStatement, type StatementAccount,
} from './common.ts'

/** Texto depois de cada `<TAG>` até o próximo `<` ou fim de linha. */
const values = (text: string, tag: string): string[] =>
  Array.from(text.matchAll(new RegExp(`<${tag}>([^<\\r\\n]*)`, 'gi')), (match) => match[1].trim())
const value = (text: string, tag: string): string | null =>
  new RegExp(`<${tag}>([^<\\r\\n]*)`, 'i').exec(text)?.[1].trim() ?? null

/**
 * Separa o conteúdo dos `<TAG>…</TAG>` fechados do resto do texto. Linear:
 * para no primeiro que não fecha.
 */
function aggregates(text: string, tag: string): { inside: string[]; outside: string } {
  const open = new RegExp(`<${tag}>`, 'gi')
  const close = new RegExp(`</${tag}>`, 'gi')
  const inside: string[] = []
  let outside = ''
  let kept = 0
  for (let start = open.exec(text); start; start = open.exec(text)) {
    close.lastIndex = open.lastIndex
    const end = close.exec(text)
    if (!end) break
    inside.push(text.slice(open.lastIndex, end.index))
    outside += text.slice(kept, start.index)
    kept = open.lastIndex = close.lastIndex
  }
  return { inside, outside: outside + text.slice(kept) }
}

/** Uma conta por arquivo: misturar juntaria lançamentos sob o banco escolhido. */
function account(text: string): StatementAccount | null {
  const accounts = ([['BANKACCTFROM', false], ['CCACCTFROM', true]] as const).flatMap(([tag, isCard]) =>
    aggregates(text, tag).inside.flatMap((block) => {
      const accountId = value(block, 'ACCTID')
      return accountId === null ? [] : [{ bankId: value(block, 'BANKID'), branchId: value(block, 'BRANCHID'), accountId, isCard }]
    }))
  if (new Set(accounts.map((a) => `${a.bankId ?? ''}\n${a.accountId}`)).size > 1) throw new ImportError('multipleAccounts')
  return accounts[0] ?? null
}

export function parseOFX(data: Uint8Array, today: string): ParsedStatement {
  const head = new TextDecoder().decode(data.subarray(0, 1024))
  const text = decode(data, /^CHARSET:(.*)$/im.exec(head)?.[1].trim())
  if (!text.trim()) throw new ImportError('emptyFile')

  // ORIGCURRENCY só registra a moeda original de um valor já convertido.
  const checked = aggregates(text, 'ORIGCURRENCY').outside
  if ([...values(checked, 'CURDEF'), ...values(checked, 'CURSYM')].some((c) => c.toUpperCase() !== 'BRL')) {
    throw new ImportError('unsupportedCurrency')
  }
  const statementAccount = account(text)

  const blocks = text.split(/<STMTTRN>/i).slice(1)
  if (!blocks.length) throw new ImportError('missingTag', 1)
  if (blocks.length > MAX_TRANSACTIONS) throw new ImportError('tooManyTransactions')

  const transactions = blocks.map((block, index) => {
    const line = index + 1
    const body = block.split(/<\/STMTTRN>/i)[0]
    const posted = value(body, 'DTPOSTED')
    const raw = value(body, 'TRNAMT')
    if (posted === null || raw === null) throw new ImportError('missingTag', line)
    // "20250203120000[-3:BRT]" ou só "20250203".
    const digits = /^(\d{4})(\d{2})(\d{2})/.exec(posted)
    const date = digits && civilDate(Number(digits[1]), Number(digits[2]), Number(digits[3]))
    if (!date) throw new ImportError('invalidDate', line)
    checkDate(date, today, line)
    const cents = amountCents(raw.replaceAll(',', '.'))
    if (cents === null) throw new ImportError('invalidAmount', line)
    const description = [value(body, 'NAME'), value(body, 'MEMO')].filter(Boolean).join(' - ')
    return { date, cents, description: description || NO_DESCRIPTION, externalId: value(body, 'FITID') || null }
  })
  return { transactions, account: statementAccount }
}
