import { CategorySelect } from '../components/CategorySelect.tsx'
import { Chip } from '../components/Chip.tsx'
import { Icon } from '../components/Icon.tsx'
import { TransactionList } from '../components/TransactionList.tsx'
import { capitalize, fold, money, MONTHS, newestFirst, plural, shiftMonth } from '../lib/format.ts'
import { monthSummary } from '../lib/summary.ts'
import { cardBankIds, isRefund } from '../lib/transfers.ts'
import type { State } from '../lib/types.ts'

export type LedgerFilters = { month: string; search: string; kind: '' | 'receita' | 'gasto'; bankId: string; categoryId: string }

type Props = { data: State; filters: LedgerFilters; onChange: (patch: Partial<LedgerFilters>) => void }

export function Ledger({ data, filters, onChange }: Props) {
  const { month, search, kind, categoryId } = filters
  // Um banco excluído não pode continuar filtrando.
  const bankId = data.banks.some((b) => b.id === filters.bankId) ? filters.bankId : ''
  const cards = cardBankIds(data)
  const query = fold(search.trim())
  const inMonth = data.transactions.filter((t) => t.date.startsWith(month))
  const list = newestFirst(
    inMonth.filter((t) => {
      // Estorno é saída abatida, como nos totais.
      const expense = t.cents < 0 || isRefund(t.cents, t.name, cards.has(t.bankId))
      return (
        (!kind || (kind === 'gasto') === expense) &&
        (!bankId || t.bankId === bankId) &&
        (!categoryId || t.categoryId === categoryId) &&
        (!query || fold(t.name).includes(query))
      )
    }),
  )
  const totals = monthSummary({ ...data, transactions: list }, month)
  const [year, number] = month.split('-').map(Number) as [number, number]

  return (
    <section className="glass card ledger">
      <div className="ledger-filters">
        <div className="ledger-line">
          <div className="month">
            <button type="button" aria-label="Mês anterior" onClick={() => onChange({ month: shiftMonth(month, -1) })}>
              <Icon d="m15 18-6-6 6-6" size={18} width={2.4} />
            </button>
            <span aria-live="polite">{capitalize(MONTHS[number - 1]!)} {year}</span>
            <button type="button" aria-label="Próximo mês" onClick={() => onChange({ month: shiftMonth(month, 1) })}>
              <Icon d="m9 18 6-6-6-6" size={18} width={2.4} />
            </button>
          </div>
          <input className="field ledger-search" aria-label="Buscar lançamentos" placeholder="Buscar por descrição" value={search} onChange={(event) => onChange({ search: event.target.value })} />
          <div className="ledger-category">
            <CategorySelect
              categories={data.categories}
              value={categoryId}
              onChange={(id) => onChange({ categoryId: id })}
              all
              meta={(id) => String(inMonth.filter((t) => !id || t.categoryId === id).length || '')}
            />
          </div>
        </div>
        <div className="chips">
          <Chip pressed={!kind} onClick={() => onChange({ kind: '' })}>Tudo</Chip>
          <Chip pressed={kind === 'receita'} onClick={() => onChange({ kind: 'receita' })}>Entradas</Chip>
          <Chip pressed={kind === 'gasto'} onClick={() => onChange({ kind: 'gasto' })}>Saídas</Chip>
          <span className="divider" aria-hidden="true" />
          <Chip pressed={!bankId} onClick={() => onChange({ bankId: '' })}>Todos os bancos</Chip>
          {data.banks.map((b) => (
            <Chip key={b.id} pressed={bankId === b.id} onClick={() => onChange({ bankId: b.id })}>{b.name}</Chip>
          ))}
        </div>
        <div className="ledger-totals tabular">
          <span>{plural(list.length, 'lançamento', 'lançamentos')}</span>
          <span>Entradas <strong className="positive">{money(totals.incomeCents)}</strong></span>
          <span>Saídas <strong className="negative">{money(totals.spentCents)}</strong></span>
        </div>
      </div>
      <TransactionList data={data} list={list} empty={inMonth.length ? 'Nenhum lançamento com esses filtros.' : 'Nenhum lançamento neste mês.'} />
    </section>
  )
}
