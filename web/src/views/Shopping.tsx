import { useState, type FormEvent } from 'react'
import { Field, FormDialog, type FormError } from '../components/Form.tsx'
import { plural } from '../lib/format.ts'
import type { ShoppingItem, State } from '../lib/types.ts'
import { store } from '../store.ts'

const put = (item: ShoppingItem, text: string) => void store.commit({ put: { shopping: [item] } }, text)

const values = (form: FormData) => ({ name: String(form.get('name')).trim(), quantity: String(form.get('quantity')).trim() })

export function Shopping({ data }: { data: State }) {
  const [editing, setEditing] = useState<ShoppingItem | null>(null)
  // A ordenação é estável: dentro de cada grupo vale a ordem de criação.
  const items = data.shopping.toSorted((a, b) => Number(a.done) - Number(b.done))
  const done = items.filter((item) => item.done)

  function add(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = event.currentTarget
    const typed = values(new FormData(form))
    ;(form.elements.namedItem('name') as HTMLInputElement).focus()
    if (!typed.name) return
    put({ id: crypto.randomUUID(), ...typed, done: false }, `Item adicionado: ${typed.name}`)
    form.reset()
  }

  function clearDone() {
    void store.commit({ delete: { shopping: done.map((item) => item.id) } }, plural(done.length, 'item excluído', 'itens excluídos'))
    // O botão some junto; o foco vai para o título em vez de se perder.
    document.getElementById('titulo')?.focus({ preventScroll: true })
  }

  return (
    <section className="glass card shopping" aria-labelledby="t-compras">
      <form className="shopping-add" onSubmit={add}>
        <Field label="Item" name="name" maxLength={100} placeholder="Ex.: Leite" autoComplete="off" enterKeyHint="done" />
        <Field label="Quantidade (opcional)" name="quantity" maxLength={20} placeholder="Ex.: 2 ou 500 g" autoComplete="off" enterKeyHint="done" />
        <button type="submit" className="primary">Adicionar</button>
      </form>
      <div className="card-head">
        <h2 id="t-compras">{plural(items.length - done.length, 'item faltando', 'itens faltando')}</h2>
        {done.length > 0 && <button type="button" className="link" onClick={clearDone}>Limpar marcados</button>}
      </div>
      {items.length ? (
        <ul>
          {items.map((item) => (
            <li key={item.id} className={item.done ? 'done' : undefined}>
              <label className="check">
                <input type="checkbox" checked={item.done} onChange={() => put({ ...item, done: !item.done }, `Item ${item.done ? 'desmarcado' : 'marcado'}: ${item.name}`)} />
                <span>
                  {item.name}
                  {item.quantity && <small>{item.quantity}</small>}
                </span>
              </label>
              <button type="button" className="link" aria-label={`Editar ${item.name}`} onClick={() => setEditing(item)}>Editar</button>
            </li>
          ))}
        </ul>
      ) : (
        <p className="empty">A lista está vazia. Anote acima o que precisa comprar.</p>
      )}
      {editing && <ShoppingDialog item={editing} onClose={() => setEditing(null)} />}
    </section>
  )
}

function ShoppingDialog({ item, onClose }: { item: ShoppingItem; onClose: () => void }) {
  function save(form: FormData): FormError | void {
    const typed = values(form)
    if (!typed.name) return { message: 'Informe o nome.', field: 'name' }
    put({ ...item, ...typed }, `${typed.name}: alterações salvas`)
  }

  function remove() {
    void store.commit({ delete: { shopping: [item.id] } }, `Item excluído: ${item.name}`)
  }

  return (
    <FormDialog title="Editar item" onClose={onClose} onSave={save} remove={{ confirm: `Excluir ${item.name}?`, run: remove }}>
      <Field label="Item" name="name" defaultValue={item.name} maxLength={100} data-autofocus />
      <Field label="Quantidade (opcional)" name="quantity" defaultValue={item.quantity} maxLength={20} />
    </FormDialog>
  )
}
