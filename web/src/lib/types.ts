// Contrato da API (PLANO.md, "Finup Web"). Dinheiro em centavos com sinal; datas YYYY-MM-DD.
export type BankType = 'Conta corrente' | 'Conta digital' | 'Poupança' | 'Cartão de crédito' | 'Dinheiro'
export type Bank = { id: string; name: string; type: BankType; color: string; initialCents: number; main: boolean }
export type Category = { id: string; name: string; icon: string; color: string; kind: 'gasto' | 'receita' | 'ambos' }
export type Transaction = {
  id: string
  date: string
  name: string
  categoryId: string
  bankId: string
  cents: number
  source: 'Manual' | 'Importado'
  isTransfer: boolean
  transferSetByUser: boolean
  dedupeKey: string | null
}
export type ShoppingItem = { id: string; name: string; quantity: string /* '' = não informada */; done: boolean }
export type Settings = { dailyLimitCents: number; monthBudgetCents: number }
export type State = { banks: Bank[]; categories: Category[]; transactions: Transaction[]; settings: Settings; shopping: ShoppingItem[] }
export type Changes = {
  put?: { banks?: Bank[]; categories?: Category[]; transactions?: Transaction[]; shopping?: ShoppingItem[] }
  delete?: { banks?: string[]; categories?: string[]; transactions?: string[]; shopping?: string[] }
  settings?: Settings
}

/** Aviso no rodapé; `undo` é a mudança inversa usada pelo "Desfazer". */
export type Toast = { text: string; undo?: Changes }
