const BRL = new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' })

/** Centavos em "R$ 1.234,56", com o sinal de menos tipográfico. */
export const money = (cents: number): string => BRL.format(cents / 100).replace('-', '−')
