// Fatura em CSV costuma trazer a compra positiva. Regra pura, para portar igual ao iOS (#45).
import { isCardPayment, isRefund } from '../transfers.ts'
import type { ParsedTransaction } from './common.ts'

/**
 * Num cartão, a maioria das compras positiva quer dizer que o arquivo veio com o
 * sinal trocado. Pagamento e estorno reconhecidos pelo nome não contam, nem valor zero.
 * Só serve para avisar: inverter é sempre escolha de quem importa.
 */
export function signsLookInverted(transactions: ParsedTransaction[], isCard: boolean): boolean {
  if (!isCard) return false
  const purchases = transactions.filter(
    (t) => t.cents !== 0 && !isCardPayment(t.description) && !isRefund(1, t.description, false),
  )
  return purchases.filter((t) => t.cents > 0).length * 2 > purchases.length
}
