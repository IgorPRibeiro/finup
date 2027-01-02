// Erros, limites e conversões que os parsers dividem (StatementParser.swift).

export type ImportErrorCode =
  | 'unsupportedFormat' | 'fileTooLarge' | 'tooManyTransactions' | 'emptyFile' | 'unreadableEncoding' | 'binaryFile'
  | 'missingColumns' | 'columnCount' | 'invalidDate' | 'invalidAmount' | 'unclosedQuotes' | 'missingTag' | 'dateOutOfRange'
  | 'unsupportedCurrency' | 'multipleAccounts' | 'protectedPDF' | 'unsupportedPDF'

/** Nunca leva conteúdo do arquivo. `line`: linha no CSV, número do bloco no OFX. */
export class ImportError extends Error {
  code: ImportErrorCode
  line?: number
  constructor(code: ImportErrorCode, line?: number) {
    super(line === undefined ? code : `${code} (${line})`)
    this.code = code
    this.line = line
  }
}

export type ParsedTransaction = { date: string; cents: number; description: string; externalId: string | null }
export type StatementAccount = { bankId: string | null; branchId: string | null; accountId: string; isCard: boolean }
export type ParsedStatement = {
  transactions: ParsedTransaction[]
  account: StatementAccount | null
  /** Só na fatura: o total impresso e a soma lida (sem pagamentos), com o sinal do app. */
  bill?: { statedCents: number; readCents: number }
}

export const MAX_FILE_BYTES = 10 * 1024 * 1024
/** Uma importação é uma chamada da API (o iOS aceita 50.000). */
export const MAX_TRANSACTIONS = 5_000
export const NO_DESCRIPTION = 'Lançamento sem descrição'

/** Até 13 dígitos inteiros e 2 casas, ponto como separador. */
export function amountCents(text: string): number | null {
  const match = /^([+-]?)([0-9]{1,13})(?:\.([0-9]{1,2}))?$/.exec(text)
  if (!match) return null
  const cents = Number(match[2]) * 100 + Number((match[3] ?? '').padEnd(2, '0'))
  return match[1] === '-' && cents ? -cents : cents
}

/** YYYY-MM-DD se o dia existe, senão `null`. */
export function civilDate(year: number, month: number, day: number): string | null {
  const date = new Date(0)
  date.setUTCFullYear(year, month - 1, day)
  const exists = date.getUTCFullYear() === year && date.getUTCMonth() === month - 1 && date.getUTCDate() === day
  return exists ? date.toISOString().slice(0, 10) : null
}

/** De 2000-01-01 até 366 dias depois de hoje. */
export function checkDate(date: string, today: string, line: number): string {
  const latest = new Date(Date.parse(today) + 366 * 86_400_000).toISOString().slice(0, 10)
  if (date < '2000-01-01' || date > latest) throw new ImportError('dateOutOfRange', line)
  return date
}

/**
 * Bytes em texto como no iOS: UTF-16 com BOM; UTF-8 válido; senão CP1252, ou
 * ISO-8859-1 se o arquivo declarar (o TextDecoder trata "iso-8859-1" como CP1252).
 */
export function decode(data: Uint8Array, declaredCharset = ''): string {
  if (!data.length) throw new ImportError('emptyFile')
  const bigEndian = data[0] === 0xfe && data[1] === 0xff
  if (bigEndian || (data[0] === 0xff && data[1] === 0xfe)) {
    if (data.length % 2) throw new ImportError('unreadableEncoding')
    const bytes = bigEndian ? data.map((_, i) => data[i ^ 1]) : data
    const text = new TextDecoder('utf-16le').decode(bytes).replaceAll('\uFEFF', '')
    if (text.includes('\0')) throw new ImportError('binaryFile')
    return text
  }
  if (data.includes(0)) throw new ImportError('binaryFile')
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(data)
  } catch {
    if (!declaredCharset.includes('8859-1')) return new TextDecoder('windows-1252').decode(data)
    return Array.from(data, (byte) => String.fromCharCode(byte)).join('')
  }
}
