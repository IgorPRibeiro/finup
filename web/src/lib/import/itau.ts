// Fatura do cartão Itaú em PDF: glifos → células → lançamentos. Porte igual no iOS:
// a descrição entra na chave de repetido, então as duas plataformas têm de gerar o mesmo texto.
import {
  amountCents, checkDate, civilDate, ImportError, MAX_TRANSACTIONS, NO_DESCRIPTION,
  type ParsedStatement, type ParsedTransaction,
} from './common.ts'

export type Glyph = { char: string; x: number; end: number; y: number; size: number }
type Cell = { text: string; x: number; end: number; y: number; size: number }

const WORD_GAP = 0.19 // em: o PDF não tem espaço, só vão (kerning ≈ 0,06; espaço ≈ 0,26)
const CELL_GAP = 1 // em
const AMOUNT = /^-?\d{1,3}(\.\d{3})*,\d{2}$/
const DAY = /^(\d{2})\/(\d{2})$/

/** Sem acento, espaço e caixa, para comparar rótulos e valores. */
const tight = (text: string) => text.normalize('NFD').replace(/\p{M}/gu, '').replace(/\s/g, '').toLowerCase()
const isAmount = (cell: Cell) => AMOUNT.test(tight(cell.text))

/** Centavos com o sinal do app: no PDF a compra é positiva. */
function appCents(text: string, line: number): number {
  const cents = amountCents(tight(text).replaceAll('.', '').replace(',', '.'))
  if (cents === null) throw new ImportError('invalidAmount', line)
  return 0 - cents // 0 - 0 não vira -0
}

/** Linhas de cima para baixo: entra na anterior quem está a menos de `tolerance` dela. */
function linesOf<T extends { y: number }>(items: T[], tolerance: number, anchor: (line: T[]) => T): T[][] {
  const lines: T[][] = []
  for (const item of [...items].sort((a, b) => b.y - a.y)) {
    const line = lines.at(-1)
    if (line && anchor(line).y - item.y < tolerance) line.push(item)
    else lines.push([item])
  }
  return lines
}

function cellsOf(glyphs: Glyph[]): Cell[] {
  return linesOf(glyphs.filter((g) => g.char.trim()), 1.5, (line) => line.at(-1)!).flatMap((line) => {
    const cells: Cell[] = []
    for (const g of line.sort((a, b) => a.x - b.x)) {
      const last = cells.at(-1)
      const gap = last ? (g.x - last.end) / g.size : Infinity
      if (!last || gap > CELL_GAP) cells.push({ text: g.char, x: g.x, end: g.end, y: g.y, size: g.size })
      else {
        last.text += (gap > WORD_GAP ? ' ' : '') + g.char
        last.end = Math.max(last.end, g.end)
      }
    }
    return cells
  })
}

/**
 * A data mais recente que não passa da emissão. Parcela n/m anda n-1 meses a
 * partir da compra, para cair no mês da fatura (o dia encolhe se o mês for curto).
 */
export function dateOf(day: number, month: number, issued: string, installment: number): string | null {
  if (!civilDate(2000, month, day)) return null
  const year = Number(issued.slice(0, 4))
  let best: string | null = null
  for (let back = 0; back <= 9; back++) {
    // Sem o deslocamento também: a anuidade já vem com a data do próprio mês.
    for (const shift of new Set([0, installment - 1])) {
      const index = month - 1 + shift
      const y = year - back + Math.floor(index / 12)
      const m = index % 12 + 1
      const last = new Date(Date.UTC(y, m, 0)).getUTCDate()
      if (!shift && day > last) continue
      const date = civilDate(y, m, Math.min(day, last))
      if (date && date <= issued && (!best || date > best)) best = date
    }
  }
  return best
}

/** As colunas de lançamentos da página: cada cabeçalho "DATA … VALOR EM R$". */
function columnsOf(cells: Cell[]): { x: number; end: number }[] {
  const columns = new Map<number, { x: number; end: number }>()
  for (const head of cells.filter((c) => tight(c.text) === 'data').sort((a, b) => a.x - b.x)) {
    const right = cells
      .filter((c) => Math.abs(c.y - head.y) < 3 && c.x > head.x && /^(valoremr\$|r\$)$/.test(tight(c.text)))
      .sort((a, b) => a.x - b.x)[0]
    const key = Math.round(head.x / 10)
    if (right && !columns.has(key)) columns.set(key, { x: head.x - 3, end: right.end + 5 })
  }
  return [...columns.values()]
}

/** "Total dos lançamentos atuais", com o sinal do app. */
function statedTotal(pages: Cell[][]): number | null {
  for (const cells of pages) {
    for (const label of cells) {
      if (!tight(label.text).endsWith('totaldoslancamentosatuais')) continue
      const value = cells
        .filter((c) => Math.abs(c.y - label.y) < 3 && c.x > label.x && isAmount(c))
        .sort((a, b) => a.x - b.x)[0]
      if (value) return appCents(value.text, 1)
    }
  }
  return null
}

export function parseItau(pages: Glyph[][], today: string): ParsedStatement {
  const cellPages = pages.map(cellsOf)
  const text = tight(cellPages.flat().map((c) => c.text).join(' '))
  const due = /vencimento:(\d{2})\/(\d{2})\/(\d{4})/.exec(text)
  const emission = /emissao:(\d{2})\/(\d{2})\/(\d{4})/.exec(text) ?? due
  const stated = statedTotal(cellPages)
  const issued = emission && civilDate(Number(emission[3]), Number(emission[2]), Number(emission[1]))
  if (!issued || stated === null) throw new ImportError('unsupportedPDF')

  const transactions: ParsedTransaction[] = []
  let read = 0
  // A seção continua de uma coluna ou página para a outra.
  let section: 'current' | 'payments' | 'future' | 'services' = 'current'
  for (const cells of cellPages) {
    for (const column of columnsOf(cells)) {
      const inside = cells.filter((c) => c.x >= column.x && c.end <= column.end)
      // O lançamento cuja descrição ainda pode continuar na linha de baixo.
      let open: { row: ParsedTransaction; x: number; y: number } | null = null
      for (const line of linesOf(inside, 3, (l) => l[0]!)) {
        line.sort((a, b) => a.x - b.x)
        const first = line[0]!
        const head = tight(first.text)
        if (head.startsWith('pagamentosefetuados')) section = 'payments'
        else if (head.startsWith('comprasparceladas')) section = 'future'
        else if (head.startsWith('lancamentos')) section = head.includes('produtoseservicos') ? 'services' : 'current'
        const day = DAY.exec(head)
        const amount = line.findLastIndex(isAmount)
        if (day && amount > 1) {
          const description = line.slice(1, amount).filter((c) => !isAmount(c)).map((c) => c.text).join(' ')
          const part = /(\d{2})\/(\d{2})$/.exec(description)
          const installment = part && Number(part[1]) >= 1 && Number(part[1]) <= Number(part[2]) ? Number(part[1]) : 1
          const number = transactions.length + 1
          const date = dateOf(Number(day[1]), Number(day[2]), issued, installment)
          if (!date) throw new ImportError('invalidDate', number)
          open = null
          if (section === 'future') continue
          if (number > MAX_TRANSACTIONS) throw new ImportError('tooManyTransactions')
          const cents = appCents(line[amount]!.text, number)
          const row = { date: checkDate(date, today, number), cents, description, externalId: null }
          transactions.push(row)
          if (section !== 'payments') read += cents
          // Só em "produtos e serviços": nas compras, a linha de baixo é categoria e cidade.
          if (section === 'services') open = { row, x: line[1]!.x, y: first.y }
        } else if (open && line.length === 1 && Math.abs(first.x - open.x) < 3 && open.y - first.y < 2 * first.size) {
          open.row.description += ' ' + first.text
          open.y = first.y
        } else {
          open = null
        }
      }
    }
  }
  if (!transactions.length) throw new ImportError('emptyFile')
  for (const t of transactions) t.description ||= NO_DESCRIPTION

  const accountId = /\d{4}\.?x{4}\.?x{4}\.?(\d{4})/.exec(text)?.[1] ?? ''
  return {
    transactions,
    account: { bankId: null, branchId: null, accountId, isCard: true },
    bill: { statedCents: stated, readCents: read },
  }
}
