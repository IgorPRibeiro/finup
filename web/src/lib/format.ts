const BRL = new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' })

/** Centavos em "R$ 1.234,56", com o sinal de menos tipográfico. */
export const money = (cents: number): string => BRL.format(cents / 100).replace('-', '−')

/** Centavos no formato de um campo de valor ("-1234,56"); zero fica vazio. */
export const amountText = (cents: number): string => (cents ? (cents / 100).toFixed(2).replace('.', ',') : '')

export const initials = (name: string): string => {
  const words = name.trim().split(/\s+/)
  return ((words[0]?.[0] ?? '?') + (words.length > 1 ? words.at(-1)![0] : '')).toUpperCase()
}

export const plural = (n: number, one: string, many: string): string => `${n} ${n === 1 ? one : many}`

/** O dia civil local do navegador, YYYY-MM-DD. */
export const todayISO = (): string => new Intl.DateTimeFormat('en-CA').format(new Date())

export const MONTHS = ['janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', 'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro']
const WEEKDAYS = ['dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sáb']

/** "Hoje, 14 nov" ou "sáb, 14 nov"; datas de outro ano levam o ano. */
export function dayLabel(date: string, today: string): string {
  const [year, month, day] = date.split('-').map(Number) as [number, number, number]
  const short = `${day} ${MONTHS[month - 1]!.slice(0, 3)}${date.slice(0, 4) === today.slice(0, 4) ? '' : ` ${year}`}`
  return `${date === today ? 'Hoje' : WEEKDAYS[new Date(Date.UTC(year, month - 1, day)).getUTCDay()]}, ${short}`
}

/** Com "+" ou "−" na frente. */
export const signedMoney = (cents: number): string => (cents < 0 ? money(cents) : `+${money(cents)}`)

export const capitalize = (text: string): string => text.charAt(0).toUpperCase() + text.slice(1)

/** Mês YYYY-MM deslocado em `delta` meses. */
export function shiftMonth(month: string, delta: number): string {
  const [year, m] = month.split('-').map(Number) as [number, number]
  return new Date(Date.UTC(year, m - 1 + delta, 1)).toISOString().slice(0, 7)
}

/** Sem acento e em minúsculas, para busca. */
export const fold = (text: string): string => text.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase()

/** Do mais novo ao mais antigo; no mesmo dia, o último registrado primeiro. */
export const newestFirst = <T extends { date: string }>(list: T[]): T[] => list.toReversed().sort((a, b) => b.date.localeCompare(a.date))
