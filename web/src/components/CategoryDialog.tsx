import { useState } from 'react'
import { plural } from '../lib/format.ts'
import type { Category, State } from '../lib/types.ts'
import { store } from '../store.ts'
import { Choices, ColorPicker, Field, FormDialog, Group, type FormError } from './Form.tsx'
import { CATEGORY_ICONS, Icon } from './Icon.tsx'

const MAX_ITEMS = 5000 // teto da API por chamada

type Props = { data: State; category?: Category; initialKind: Category['kind']; onClose: () => void }

export function CategoryDialog({ data, category, initialKind, onClose }: Props) {
  const [kind, setKind] = useState(category?.kind ?? initialKind)
  const [icon, setIcon] = useState(category?.icon ?? 'cart')
  const [color, setColor] = useState(category?.color ?? '#0A84FF')
  const moved = data.transactions.filter((t) => t.categoryId === category?.id)

  function save(form: FormData): FormError | void {
    const name = String(form.get('name')).trim()
    if (!name) return { message: 'Informe o nome.', field: 'name' }
    const same = (c: Category) => c.id !== category?.id && c.name.toLocaleLowerCase('pt-BR') === name.toLocaleLowerCase('pt-BR')
    if (data.categories.some(same)) return { message: 'Já existe uma categoria com esse nome. Escolha outro.', field: 'name' }
    const saved: Category = { id: category?.id ?? crypto.randomUUID(), name, kind, icon, color }
    void store.commit({ put: { categories: [saved] } }, category ? `${name}: alterações salvas` : `${name} adicionada`)
  }

  function remove(): FormError | void {
    if (moved.length + 1 > MAX_ITEMS) return { message: `Esta categoria tem ${moved.length} lançamentos, mais do que dá para mover de uma vez.` }
    void store.commit(
      { delete: { categories: [category!.id] }, put: { transactions: moved.map((t) => ({ ...t, categoryId: 'outros' })) } },
      'Categoria excluída',
    )
  }

  return (
    <FormDialog
      title={category ? 'Editar categoria' : 'Adicionar categoria'}
      onClose={onClose}
      onSave={save}
      remove={category && category.id !== 'outros' ? { confirm: `Excluir ${category.name}?${moved.length ? ` ${plural(moved.length, 'lançamento passa', 'lançamentos passam')} para Outros.` : ''}`, run: remove } : undefined}
    >
      <Field label="Nome da categoria" name="name" defaultValue={category?.name} placeholder="Ex.: Educação" maxLength={60} data-autofocus />
      <Choices label="Usar em" value={kind} options={[['gasto', 'Gastos'], ['receita', 'Receitas'], ['ambos', 'Os dois']]} onChange={setKind} />
      <Group label="Ícone" className="icon-grid">
        {Object.entries(CATEGORY_ICONS).map(([key, [label, d]]) => (
          <button key={key} type="button" aria-label={label} aria-pressed={key === icon} style={key === icon ? { background: `${color}40`, color, boxShadow: `inset 0 0 0 2px ${color}` } : undefined} onClick={() => setIcon(key)}>
            <Icon d={d} />
          </button>
        ))}
      </Group>
      <ColorPicker value={color} onChange={setColor} />
    </FormDialog>
  )
}
