// "Por categoria": rosca e lista; tocar numa categoria abre o Extrato filtrado.
import { useState } from 'react'
import { money } from '../lib/format.ts'
import { monthSummary, spentByCategory } from '../lib/summary.ts'
import type { State } from '../lib/types.ts'
import { CategoryTile } from './CategoryTile.tsx'

const RING = 2 * Math.PI * 58

export function CategoryRing({ data, month, onPick }: { data: State; month: string; onPick: (categoryId: string) => void }) {
  const [hovered, setHovered] = useState('')
  const sums = spentByCategory(data, month)
  const sum = sums.reduce((total, s) => total + s.cents, 0)
  const slices = sums.map((s, i) => {
    const start = sums.slice(0, i).reduce((total, p) => total + p.cents, 0)
    return { ...s, category: data.categories.find((c) => c.id === s.categoryId), at: (start / sum) * RING, length: (s.cents / sum) * RING }
  })
  const hot = slices.find((s) => s.categoryId === hovered)

  return (
    <>
      <div className="ring">
        <svg className="mark" viewBox="0 0 140 140" aria-hidden="true">
          <circle cx="70" cy="70" r="58" stroke="rgba(255,255,255,0.08)" />
          {slices.map((s) => (
            <circle
              key={s.categoryId}
              cx="70"
              cy="70"
              r="58"
              stroke={s.category?.color ?? '#AEAEB2'}
              strokeDasharray={`${Math.max(1.5, s.length - (slices.length > 1 ? 2.5 : 0))} ${RING}`}
              strokeDashoffset={-s.at}
              style={{ strokeWidth: hovered === s.categoryId ? 19 : 14, opacity: hovered && hovered !== s.categoryId ? 0.35 : 1 }}
            />
          ))}
        </svg>
        <div>
          <span>{hot ? hot.category?.name : 'Total de gastos'}</span>
          <strong className="tabular">{money(hot ? hot.cents : monthSummary(data, month).spentCents)}</strong>
        </div>
      </div>
      <div className="ring-list">
        {slices.map((s) => (
          <button
            key={s.categoryId}
            type="button"
            className="row"
            onClick={() => onPick(s.categoryId)}
            onPointerEnter={() => setHovered(s.categoryId)}
            onPointerLeave={() => setHovered('')}
            onFocus={() => setHovered(s.categoryId)}
            onBlur={() => setHovered('')}
          >
            <CategoryTile category={s.category} />
            <span className="ring-name">
              <span>{s.category?.name}</span>
              <span className="row-sub tabular">{Math.round((s.cents / sum) * 100)}%</span>
            </span>
            <strong className="tabular">{money(s.cents)}</strong>
          </button>
        ))}
        {!slices.length && <p className="empty">Nenhum gasto neste mês.</p>}
      </div>
    </>
  )
}
