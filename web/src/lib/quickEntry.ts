// Valor digitado e lançamento por texto (toNum, quickAdd e guess do protótipo).
import type { Category } from './types.ts'

/**
 * "1.234,56", "45,9", "45", "1.234" (milhar) ou "-12,30" em centavos.
 * Contas com inteiros, a partir do texto. `null` se não for um valor.
 */
export function parseCents(text: string): number | null {
  let value = text.trim().replace(/^([-−]?)\s*R\$\s*/i, '$1').replace('−', '-')
  if (value.includes(',')) {
    // Ponto só pode ser de milhar quando há vírgula.
    if (!/^-?(\d{1,3}(\.\d{3})+|\d*),\d*$/.test(value)) return null
    value = value.replaceAll('.', '').replace(',', '.')
  } else if (/^-?\d{1,3}(\.\d{3})+$/.test(value)) {
    value = value.replaceAll('.', '')
  }
  const match = /^(-?)(\d*)(?:\.(\d*))?$/.exec(value)
  if (!match || !(match[2] || match[3])) return null
  const [, sign, units, decimals = ''] = match
  const digits = decimals.padEnd(3, '0')
  const cents = Number(units || 0) * 100 + Number(digits.slice(0, 2)) + (digits[2] >= '5' ? 1 : 0)
  if (!Number.isSafeInteger(cents)) return null
  return sign && cents ? -cents : cents
}

const RULES: [string, RegExp][] = [
  // "99" sozinho: não casa dentro de um valor como 1.299 ou 99,90.
  ['transp', /uber|(?<![\d.,])99(?![\d]|[.,]\d)|táxi|taxi|ônibus|gasolina|posto|metrô/],
  ['alim', /mercado|padaria|restaurante|lanche|ifood|almoço|jantar|café/],
  ['saude', /farm[aá]cia|médic|drogaria/],
  ['moradia', /aluguel|condom/],
  ['contas', /luz|água|internet|energia|telefone/],
  ['lazer', /cinema|show|streaming|bar\b/],
  ['salario', /sal[aá]rio/],
  ['freela', /freela|projeto/],
  ['compras', /compr|loja/],
]

/** Id da categoria sugerida pela descrição; `outros` quando nada casa. */
export function guess(text: string, kind: 'gasto' | 'receita', categories: Category[]): string {
  const lower = text.toLowerCase()
  const fits = (id: string) => categories.some((c) => c.id === id && (c.kind === kind || c.kind === 'ambos'))
  return RULES.find(([id, regex]) => regex.test(lower) && fits(id))?.[0] ?? 'outros'
}

/** "gastei 45 reais de Uber". `cents` com sinal; `null` sem valor. */
export function quickEntry(text: string, categories: Category[]): { cents: number; categoryId: string; name: string } | null {
  const match = /(\d[\d.]*(?:,\d{1,2})?)\s*(mil\b)?/i.exec(text)
  const value = match && parseCents(match[1].replace(/\.+$/, ''))
  if (!match || !value) return null
  const cents = value * (match[2] ? 1000 : 1)
  if (!Number.isSafeInteger(cents)) return null
  const kind = /receb|ganh|adicion|entrou|sal[aá]rio|deposit/i.test(text) ? 'receita' : 'gasto'
  // Sem o valor, para "99 reais" não virar transporte.
  const categoryId = guess(text.replace(match[0], ' '), kind, categories)
  const place = /\b(?:reais|mil|r\$)?\s*(?:de|do|da|no|na|em|com)\s+(?!r\$|\d)([^\d]+)$/i.exec(text)
  const name = place?.[1].trim().replace(/[.!?]+$/, '').replace(/^./, (c) => c.toUpperCase())
    || categories.find((c) => c.id === categoryId)?.name || 'Lançamento'
  return { cents: kind === 'gasto' ? -cents : cents, categoryId, name: name.slice(0, 200) }
}
