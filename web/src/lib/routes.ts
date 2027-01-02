// Navegação pelo endereço (#extrato): voltar e avançar do navegador funcionam sozinhos.
export type RouteId = 'inicio' | 'extrato' | 'importar' | 'compras' | 'bancos' | 'limite'

const capitalize = (text: string) => text.charAt(0).toUpperCase() + text.slice(1)
const format = (date: Date, options: Intl.DateTimeFormatOptions) => capitalize(new Intl.DateTimeFormat('pt-BR', options).format(date))

export const ROUTES: { id: RouteId; label: string; icon: string }[] = [
  { id: 'inicio', label: 'Início', icon: 'M3 10.5 12 3l9 7.5M5 9v11a1 1 0 0 0 1 1h4v-6h4v6h4a1 1 0 0 0 1-1V9' },
  { id: 'extrato', label: 'Extrato', icon: 'M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01' },
  { id: 'importar', label: 'Importar', icon: 'M12 3v12M7 10l5 5 5-5M4 15v4a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-4' },
  { id: 'compras', label: 'Lista de compras', icon: 'M3 4h2l2.4 11h9.9L20 8H6M9.5 19.5h.01M16.5 19.5h.01' },
  { id: 'bancos', label: 'Bancos e categorias', icon: 'M3 10l9-6 9 6M5 10v8M10 10v8M14 10v8M19 10v8M3 21h18' },
  { id: 'limite', label: 'Limite diário', icon: 'M4 18a9 9 0 1 1 16 0M12 14l4-5' },
]

export const routeFrom = (hash: string): RouteId => ROUTES.find((route) => `#${route.id}` === hash)?.id ?? 'inicio'

export function heading(route: RouteId, today: Date): { title: string; sub: string } {
  switch (route) {
    case 'inicio':
      return { title: format(today, { month: 'long' }), sub: format(today, { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' }) }
    case 'extrato':
      return { title: 'Extrato', sub: 'Todos os lançamentos, de todos os bancos' }
    case 'importar':
      return { title: 'Importar extrato', sub: 'Traga os lançamentos do seu banco e revise antes de salvar' }
    case 'compras':
      return { title: 'Lista de compras', sub: 'O que falta comprar, a mesma lista no app e no site' }
    case 'bancos':
      return { title: 'Bancos e categorias', sub: 'Onde o dinheiro fica e como ele é organizado' }
    case 'limite':
      return { title: 'Limite diário', sub: 'Quanto você quer gastar por dia e por mês' }
  }
}
