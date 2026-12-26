import { useEffect, useId, useRef, useState, type KeyboardEvent } from 'react'
import type { Category } from '../lib/types.ts'
import { categoryPath, Icon } from './Icon.tsx'

const ALL = { id: '', name: 'Todas as categorias', d: 'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h6v6h-6z', color: '#FFFFFF' }

type Props = {
  categories: Category[]
  value: string
  onChange: (id: string) => void
  /** Acrescenta "Todas as categorias" (valor ''). */
  all?: boolean
  /** Lista empurra o conteúdo em vez de flutuar (dentro de diálogo). */
  inline?: boolean
  /** Texto à direita de cada opção, como a contagem de lançamentos. */
  meta?: (id: string) => string
}

export function CategorySelect({ categories, value, onChange, all, inline, meta }: Props) {
  const [open, setOpen] = useState(false)
  const root = useRef<HTMLDivElement>(null)
  const button = useRef<HTMLButtonElement>(null)
  const list = useRef<HTMLDivElement>(null)
  const listId = useId()

  const items = [...(all ? [ALL] : []), ...categories.map((c) => ({ id: c.id, name: c.name, d: categoryPath(c.icon), color: c.color }))]
  const current = items.find((item) => item.id === value) ?? items[0]

  const options = () => Array.from(list.current?.querySelectorAll<HTMLButtonElement>('[role=option]') ?? [])
  const close = () => {
    setOpen(false)
    button.current?.focus()
  }

  useEffect(() => {
    if (!open) return
    list.current?.querySelector<HTMLButtonElement>('[aria-selected=true]')?.focus()
    // No diálogo a lista nasce atrás da barra de botões: rola até ela aparecer.
    if (inline) list.current?.scrollIntoView({ block: 'nearest' })
    // O Safari não foca botões no clique, então o foco não basta para saber que clicaram fora.
    const outside = (event: PointerEvent) => {
      if (!root.current?.contains(event.target as Node)) setOpen(false)
    }
    document.addEventListener('pointerdown', outside)
    return () => document.removeEventListener('pointerdown', outside)
  }, [open, inline])

  function onKeyDown(event: KeyboardEvent) {
    if (!open) {
      if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
        event.preventDefault()
        setOpen(true)
      }
      return
    }
    // Sem preventDefault no Tab: o foco volta ao botão e o navegador segue dali.
    if (event.key === 'Tab') return close()
    if (event.key === 'Escape') {
      event.preventDefault() // não fecha o diálogo em volta
      return close()
    }
    const all = options()
    const at = all.indexOf(document.activeElement as HTMLButtonElement)
    const next = { ArrowDown: (at + 1) % all.length, ArrowUp: (at - 1 + all.length) % all.length, Home: 0, End: all.length - 1 }[event.key]
    if (next === undefined) return
    event.preventDefault()
    all[next]?.focus()
  }

  if (!current) return null

  return (
    <div className="select" ref={root} onKeyDown={onKeyDown}>
      <button ref={button} type="button" className="select-button" aria-haspopup="listbox" aria-expanded={open} aria-controls={open ? listId : undefined} aria-label={`Categoria: ${current.name}`} onClick={() => setOpen(!open)}>
        <span className="select-tile" style={{ color: current.color }}><Icon d={current.d} /></span>
        <span className="ellipsis">{current.name}</span>
        <Icon className="select-chevron" d="m6 9 6 6 6-6" size={16} width={2.4} />
      </button>
      {open && (
        <div ref={list} id={listId} className={inline ? 'select-list inline' : 'select-list'} role="listbox" aria-label="Categorias">
          {items.map((item) => (
            <button
              key={item.id}
              type="button"
              role="option"
              tabIndex={-1}
              aria-selected={item.id === current.id}
              className="select-option"
              onClick={() => {
                close()
                onChange(item.id)
              }}
            >
              <span className="select-tile" style={{ color: item.color }}><Icon d={item.d} /></span>
              <span className="ellipsis">{item.name}</span>
              <span className="select-meta">{meta?.(item.id)}</span>
              <Icon className="select-check" d="M20 6 9 17l-5-5" size={16} width={3} />
            </button>
          ))}
        </div>
      )}
    </div>
  )
}
