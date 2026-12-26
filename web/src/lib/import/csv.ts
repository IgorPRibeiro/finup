// Porte de CSVStatementParser.swift.
import {
  amountCents, checkDate, civilDate, decode, ImportError, MAX_TRANSACTIONS, NO_DESCRIPTION, type ParsedStatement,
} from './common.ts'

const ALIASES = {
  date: ['data', 'date', 'data lancamento', 'data da transacao'],
  description: ['descricao', 'description', 'historico', 'lancamento', 'memo', 'title'],
  amount: ['valor', 'amount', 'value', 'valor (r$)'],
  id: ['id', 'identificador', 'fitid'],
}

type Row = { line: number; fields: string[] }

/** Uma passada: campo entre aspas pode ter separador e quebra de linha. `line` é onde a linha começa. */
function splitRows(text: string, delimiter: string): Row[] {
  const rows: Row[] = []
  let fields: string[] = []
  let field = ''
  let quoted = false
  let line = 1
  let rowLine = 1
  let rowStart = 0
  const endRow = (end: number) => {
    fields.push(field)
    if (text.slice(rowStart, end).trim()) rows.push({ line: rowLine, fields })
    fields = []
    field = ''
    // Para de ler cedo um arquivo grande demais (cabeçalho + limite).
    if (rows.length > MAX_TRANSACTIONS + 1) throw new ImportError('tooManyTransactions')
  }
  for (let i = 0; i < text.length; i++) {
    const char = text[i]
    const newline = char === '\n' || (char === '\r' && text[i + 1] !== '\n')
    if (quoted) {
      if (char === '"' && text[i + 1] === '"') {
        field += '"'
        i++
      } else if (char === '"') {
        quoted = false
      } else {
        if (newline) line++
        field += char
      }
    } else if (char === '"') {
      quoted = true
    } else if (char === delimiter) {
      fields.push(field)
      field = ''
    } else if (newline) {
      endRow(i)
      rowLine = ++line
      rowStart = i + 1
    } else if (char !== '\r') {
      field += char
    }
  }
  if (quoted) throw new ImportError('unclosedQuotes', rowLine)
  endRow(text.length)
  return rows
}

/** dd/MM/aaaa, aaaa-MM-dd ou dd/MM/aa (sempre 20aa). */
function parseDate(raw: string): string | null {
  let m = /^(\d{1,2})\/(\d{1,2})\/(\d{4}|\d{2})$/.exec(raw)
  if (m) return civilDate(Number(m[3]) + (m[3].length === 2 ? 2000 : 0), Number(m[2]), Number(m[1]))
  m = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(raw)
  return m && civilDate(Number(m[1]), Number(m[2]), Number(m[3]))
}

export function parseCSV(data: Uint8Array, today: string): ParsedStatement {
  const text = decode(data).replaceAll('\uFEFF', '')
  const headerLine = text.split(/[\r\n]+/).find((line) => line.trim())
  const rows = splitRows(text, headerLine?.includes(';') ? ';' : ',')
  if (!rows.length) throw new ImportError('emptyFile')

  const header = rows[0].fields.map((name) => name.trim().normalize('NFD').replace(/\p{M}/gu, '').toLowerCase())
  const column = (aliases: string[]) => header.findIndex((name) => aliases.includes(name))
  const date = column(ALIASES.date)
  const description = column(ALIASES.description)
  const amount = column(ALIASES.amount)
  const id = column(ALIASES.id)
  if (date < 0 || description < 0 || amount < 0) throw new ImportError('missingColumns')
  if (rows.length < 2) throw new ImportError('emptyFile')
  const needed = Math.max(date, description, amount, id)

  const transactions = rows.slice(1).map(({ line, fields }) => {
    const columns = fields.map((value) => value.trim())
    if (columns.length <= needed) throw new ImportError('columnCount', line)
    const day = parseDate(columns[date])
    if (!day) throw new ImportError('invalidDate', line)
    checkDate(day, today, line)
    const raw = columns[amount]
    const cents = amountCents(raw.includes(',') ? raw.replaceAll('.', '').replaceAll(',', '.') : raw)
    if (cents === null) throw new ImportError('invalidAmount', line)
    return { date: day, cents, description: columns[description] || NO_DESCRIPTION, externalId: columns[id] || null }
  })
  return { transactions, account: null }
}
