// Importação de extrato: ler o arquivo, tirar repetidos e montar a mudança.
import { guess } from '../quickEntry.ts'
import { cardBankIds, isRefund, transferChanges } from '../transfers.ts'
import type { Changes, State, Transaction } from '../types.ts'
import { ImportError, MAX_FILE_BYTES, MAX_TRANSACTIONS, type ParsedStatement, type ParsedTransaction } from './common.ts'
import { parseCSV } from './csv.ts'
import { parseOFX } from './ofx.ts'

export * from './common.ts'
export * from './signs.ts'

const MAX_BODY_BYTES = 2 * 1024 * 1024 // limite da API

/** Confira `file.size <= MAX_FILE_BYTES` antes de ler o arquivo na memória. */
export function parseStatement(data: Uint8Array, fileName: string, today: string): ParsedStatement {
  const extension = fileName.slice(fileName.lastIndexOf('.') + 1).toLowerCase()
  const parse = extension === 'csv' ? parseCSV : extension === 'ofx' || extension === 'qfx' ? parseOFX : null
  if (!parse) throw new ImportError('unsupportedFormat')
  if (data.length > MAX_FILE_BYTES) throw new ImportError('fileTooLarge')
  return parse(data, today)
}

/** Como `parseStatement`, e também PDF (carregado só quando preciso). */
export async function readStatement(data: Uint8Array, fileName: string, today: string): Promise<ParsedStatement> {
  if (!fileName.toLowerCase().endsWith('.pdf')) return parseStatement(data, fileName, today)
  if (data.length > MAX_FILE_BYTES) throw new ImportError('fileTooLarge')
  return (await import('./pdf.ts')).parsePDF(data, today)
}

async function sha256(text: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('')
}

/** `occurrences` conta os idênticos sem ID dentro do mesmo arquivo. */
async function dedupeKey(bankId: string, t: ParsedTransaction, occurrences: Map<string, number>): Promise<string> {
  if (t.externalId?.trim()) {
    const key = `ext:${bankId}|${t.externalId}`
    return key.length <= 200 ? key : `ext:${bankId}|sha256:${await sha256(t.externalId)}`
  }
  const key = `hash:${await sha256(`${bankId}|${t.date}|${t.cents}|${t.description.trim().toLowerCase()}`)}`
  const n = (occurrences.get(key) ?? 0) + 1
  occurrences.set(key, n)
  return n > 1 ? `${key}#${n}` : key
}

/**
 * Os lançamentos novos, para revisão, e quantos já existiam. `invert` troca o sinal
 * do arquivo inteiro; a chave de repetido continua a do valor original, para
 * reimportar (invertido ou não) nunca duplicar.
 */
export async function planImport(
  state: State, bankId: string, parsed: ParsedTransaction[], invert = false,
): Promise<{ rows: Transaction[]; duplicates: number }> {
  const taken = new Set(state.transactions.map((t) => t.dedupeKey))
  const isCard = cardBankIds(state).has(bankId)
  const occurrences = new Map<string, number>()
  const rows: Transaction[] = []
  for (const t of parsed) {
    const key = await dedupeKey(bankId, t, occurrences)
    if (taken.has(key)) continue
    taken.add(key)
    const cents = invert ? 0 - t.cents : t.cents // 0 - 0 não vira -0
    const kind = cents < 0 || isRefund(cents, t.description, isCard) ? 'gasto' : 'receita'
    rows.push({
      id: crypto.randomUUID(), date: t.date, name: t.description.slice(0, 200).toWellFormed(),
      categoryId: guess(t.description, kind, state.categories), bankId, cents,
      source: 'Importado', isTransfer: false, transferSetByUser: false, dedupeKey: key,
    })
  }
  return { rows, duplicates: parsed.length - rows.length }
}

/**
 * A chamada única da importação: as linhas revisadas já com as transferências
 * marcadas, mais os lançamentos antigos cuja marca mudou.
 */
export function importChanges(state: State, rows: Transaction[]): Changes {
  if (!rows.length) return {}
  const changed = new Map(
    transferChanges({ ...state, transactions: [...state.transactions, ...rows] }).map((t) => [t.id, t]),
  )
  const transactions = rows.map((row) => {
    const marked = changed.get(row.id)
    changed.delete(row.id)
    return marked ?? row
  })
  const changes = { put: { transactions: [...transactions, ...changed.values()] } }
  if (changes.put.transactions.length > MAX_TRANSACTIONS
    || new TextEncoder().encode(JSON.stringify(changes)).length > MAX_BODY_BYTES) {
    throw new ImportError('tooManyTransactions')
  }
  return changes
}

const MESSAGES = {
  unsupportedFormat: 'Use um arquivo .ofx, .qfx, .csv ou .pdf.',
  fileTooLarge: 'O arquivo passa de 10 MB. Exporte um período menor.',
  tooManyTransactions: 'O arquivo tem lançamentos demais para uma importação. Exporte um período menor.',
  emptyFile: 'O arquivo está vazio ou não tem lançamentos.',
  unreadableEncoding: 'Não foi possível ler a codificação do arquivo.',
  binaryFile: 'O arquivo não parece ser um extrato em texto (pode estar corrompido).',
  missingColumns: 'Não foi possível identificar as colunas de data, descrição e valor.',
  columnCount: 'colunas faltando',
  invalidDate: 'data inválida',
  invalidAmount: 'valor inválido',
  unclosedQuotes: 'aspas não fechadas',
  missingTag: 'campo obrigatório ausente',
  dateOutOfRange: 'data fora do intervalo aceito (2000 até daqui a um ano)',
  unsupportedCurrency: 'Moeda não suportada. Importe um extrato em BRL.',
  multipleAccounts: 'O arquivo tem mais de uma conta. Exporte uma de cada vez.',
  protectedPDF: 'O PDF tem senha. Salve uma cópia sem senha e tente de novo.',
  unsupportedPDF: 'Ainda não sei ler este PDF. Por enquanto, só a fatura do cartão Itaú; para os outros, use OFX ou CSV.',
}

export function importErrorMessage(error: ImportError): string {
  const message = MESSAGES[error.code]
  if (error.line === undefined) return message
  // Nos erros de linha, "Linha 3: data inválida."
  return `Linha ${error.line}: ${message.endsWith('.') ? message : `${message}.`}`
}
