import { useState } from 'react'
import { BankDialog } from '../components/BankDialog.tsx'
import { CategoryDialog } from '../components/CategoryDialog.tsx'
import { CategoryTile } from '../components/CategoryTile.tsx'
import { Chip } from '../components/Chip.tsx'
import { bankBalance } from '../lib/changes.ts'
import { initials, money, plural } from '../lib/format.ts'
import type { Bank, Category, State } from '../lib/types.ts'

export function Manage({ data }: { data: State }) {
  const [tab, setTab] = useState<'gasto' | 'receita'>('gasto')
  const [bank, setBank] = useState<Bank | 'new' | null>(null)
  const [category, setCategory] = useState<Category | 'new' | null>(null)

  function summary(id: string) {
    const list = data.transactions.filter((t) => t.categoryId === id && !t.isTransfer && (tab === 'gasto' ? t.cents < 0 : t.cents > 0))
    if (!list.length) return 'Sem lançamentos'
    return `${plural(list.length, 'lançamento', 'lançamentos')} · ${money(Math.abs(list.reduce((sum, t) => sum + t.cents, 0)))}`
  }

  return (
    <div className="columns">
      <section className="glass card banks-card" aria-labelledby="t-bancos">
        <div className="card-head">
          <h2 id="t-bancos">Bancos</h2>
          <button type="button" className="secondary" onClick={() => setBank('new')}>Adicionar banco</button>
        </div>
        <div>
          {data.banks.map((b) => (
            <button key={b.id} type="button" className="row" onClick={() => setBank(b)}>
              <span className="bank-tile" aria-hidden="true" style={{ background: `${b.color}52`, boxShadow: `inset 0 0 0 1px ${b.color}` }}>{initials(b.name)}</span>
              <span className="row-text">
                <span className="row-title">{b.name}</span>
                <span className="row-sub">{b.type}{b.main ? ' · Principal' : ''}</span>
              </span>
              <span className="bank-balance tabular">{money(bankBalance(data, b.id))}</span>
            </button>
          ))}
          {!data.banks.length && <p className="empty">Nenhum banco ainda. O primeiro que você adicionar será o principal.</p>}
        </div>
      </section>

      <section className="glass card categories-card" aria-labelledby="t-categorias">
        <div className="card-head">
          <h2 id="t-categorias">Categorias</h2>
          <button type="button" className="secondary" onClick={() => setCategory('new')}>Adicionar categoria</button>
        </div>
        <div className="chips card-head">
          <Chip pressed={tab === 'gasto'} onClick={() => setTab('gasto')}>Gastos</Chip>
          <Chip pressed={tab === 'receita'} onClick={() => setTab('receita')}>Receitas</Chip>
        </div>
        <div className="category-grid">
          {data.categories.filter((c) => c.kind === 'ambos' || c.kind === tab).map((c) => (
            <button key={c.id} type="button" className="row" onClick={() => setCategory(c)}>
              <CategoryTile category={c} size={24} />
              <span className="row-text">
                <span className="row-title">{c.name}</span>
                <span className="row-sub tabular">{summary(c.id)}</span>
              </span>
            </button>
          ))}
        </div>
      </section>

      {bank && <BankDialog data={data} bank={bank === 'new' ? undefined : bank} onClose={() => setBank(null)} />}
      {category && (
        <CategoryDialog
          data={data}
          category={category === 'new' ? undefined : category}
          initialKind={tab}
          onClose={() => setCategory(null)}
        />
      )}
    </div>
  )
}
