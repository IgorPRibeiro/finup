// Totais do Início e do Limite diário, com os critérios de SpendingSummary.swift:
// transferências fora, estorno abate o gasto. Valores de gasto são positivos
// (podem ficar negativos se num período o estorno for maior que o gasto).
// Datas YYYY-MM-DD, meses YYYY-MM; contas em UTC.
import { cardBankIds, isRefund } from './transfers.ts'
import type { State, Transaction } from './types.ts'

const DAY_MS = 86_400_000

type Point = { t: Transaction; spent: number; income: number }

function points(state: State, keep: (date: string) => boolean): Point[] {
  const cards = cardBankIds(state)
  return state.transactions.filter((t) => !t.isTransfer && keep(t.date)).map((t) => {
    const spending = t.cents < 0 || isRefund(t.cents, t.name, cards.has(t.bankId))
    return { t, spent: spending ? -t.cents : 0, income: spending ? 0 : t.cents }
  })
}

const inMonth = (month: string) => (date: string) => date.startsWith(month)
const total = (list: Point[], key: 'spent' | 'income'): number => list.reduce((sum, p) => sum + p[key], 0)

export function monthSummary(state: State, month: string): { incomeCents: number; spentCents: number; balanceCents: number } {
  const list = points(state, inMonth(month))
  const incomeCents = total(list, 'income')
  const spentCents = total(list, 'spent')
  return { incomeCents, spentCents, balanceCents: incomeCents - spentCents }
}

export const spentOn = (state: State, day: string): number => total(points(state, (date) => date === day), 'spent')

/** A semana de `today` inteira, de domingo a sábado. */
export function weekSpent(state: State, today: string): number {
  const time = Date.parse(today)
  const sunday = time - new Date(time).getUTCDay() * DAY_MS
  const [from, to] = [sunday, sunday + 6 * DAY_MS].map((ms) => new Date(ms).toISOString().slice(0, 10))
  return total(points(state, (date) => date >= from && date <= to), 'spent')
}

export function daysInMonth(month: string): number {
  const [year, m] = month.split('-').map(Number)
  return new Date(Date.UTC(year, m, 0)).getUTCDate()
}

/** Um valor por dia do mês inteiro; o índice 0 é o dia 1. */
export function dailySpent(state: State, month: string): number[] {
  const days = Array<number>(daysInMonth(month)).fill(0)
  for (const { t, spent } of points(state, inMonth(month))) days[Number(t.date.slice(8)) - 1] += spent
  return days
}

export function cumulative(values: number[]): number[] {
  let sum = 0
  return values.map((value) => (sum += value))
}

/** Só categorias com gasto maior que zero, da maior para a menor. */
export function spentByCategory(state: State, month: string): { categoryId: string; cents: number }[] {
  const sums = new Map<string, number>()
  for (const { t, spent } of points(state, inMonth(month))) sums.set(t.categoryId, (sums.get(t.categoryId) ?? 0) + spent)
  return [...sums].filter(([, cents]) => cents > 0).map(([categoryId, cents]) => ({ categoryId, cents })).sort((a, b) => b.cents - a.cents)
}

/**
 * Quanto gastar por dia nos dias depois de hoje para fechar no orçamento
 * (reais inteiros). No último dia vale o próprio dia. `null` sem orçamento.
 */
export function suggestedDailyLimit(state: State, today: string): { cents: number; days: number } | null {
  const budget = state.settings.monthBudgetCents
  if (!budget) return null
  const month = today.slice(0, 7)
  const days = Math.max(1, daysInMonth(month) - Number(today.slice(8)))
  const left = budget - monthSummary(state, month).spentCents
  return { cents: Math.max(0, Math.floor(left / days / 100) * 100), days }
}
