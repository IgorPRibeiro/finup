import { useState } from 'react'
import { dayLabel, signedMoney, todayISO } from '../lib/format.ts'
import type { State, Transaction } from '../lib/types.ts'
import { CategoryTile } from './CategoryTile.tsx'
import { TransactionDialog } from './TransactionDialog.tsx'

/** Linhas de lançamento; tocar numa abre a edição. */
export function TransactionList({ data, list, empty }: { data: State; list: Transaction[]; empty: string }) {
  const [editing, setEditing] = useState<Transaction | null>(null)
  const categories = new Map(data.categories.map((c) => [c.id, c]))
  const banks = new Map(data.banks.map((b) => [b.id, b]))
  const today = todayISO()

  return (
    <div>
      {list.map((t) => {
        const category = categories.get(t.categoryId)
        const bank = banks.get(t.bankId)
        return (
          <button key={t.id} type="button" className="row" onClick={() => setEditing(t)}>
            <CategoryTile category={category} />
            <span className="tx-cells">
              <span className="row-text tx-name">
                <span className="row-title">{t.name}</span>
                <span className="row-sub">{category?.name}{t.isTransfer && <span className="badge">Transferência</span>}</span>
              </span>
              <span className="tx-bank">
                <span className="dot" aria-hidden="true" style={{ background: bank?.color }} />
                <span>{bank?.name}</span>
              </span>
              <span className="tx-when">{dayLabel(t.date, today)}</span>
            </span>
            <span className={`tx-amount tabular${t.isTransfer ? ' muted' : t.cents > 0 ? ' positive' : ''}`}>{signedMoney(t.cents)}</span>
          </button>
        )
      })}
      {!list.length && <p className="empty">{empty}</p>}
      {editing && <TransactionDialog data={data} transaction={editing} onClose={() => setEditing(null)} />}
    </div>
  )
}
