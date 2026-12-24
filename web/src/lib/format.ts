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
