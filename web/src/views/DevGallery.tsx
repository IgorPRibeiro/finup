// Só em desenvolvimento (#dev): exercita componentes, gravação e Desfazer com dados sintéticos.
import { useState } from 'react'
import { CategorySelect } from '../components/CategorySelect.tsx'
import { Chip } from '../components/Chip.tsx'
import { Dialog } from '../components/Dialog.tsx'
import type { Bank, Transaction } from '../lib/types.ts'
import { store, useStore } from '../store.ts'

export default function DevGallery() {
  const data = useStore().data!
  const [category, setCategory] = useState('')
  const [bankId, setBankId] = useState('')
  const [open, setOpen] = useState(false)
  const last = data.transactions.at(-1)

  function add() {
    const main = data.banks.find((b) => b.main)
    const bank: Bank = main ?? { id: crypto.randomUUID(), name: 'Banco Demo', type: 'Conta corrente', color: '#0A84FF', initialCents: 100_000, main: true }
    const transaction: Transaction = {
      id: crypto.randomUUID(), date: new Intl.DateTimeFormat('en-CA').format(new Date()), name: 'Exemplo', categoryId: 'outros',
      bankId: bank.id, cents: -1200, source: 'Manual', isTransfer: false, transferSetByUser: false, dedupeKey: null,
    }
    void store.commit({ put: { banks: main ? [] : [bank], transactions: [transaction] } }, 'Gasto de R$ 12,00 adicionado')
  }

  return (
    <section className="glass gallery">
      <p>{data.banks.length} bancos, {data.categories.length} categorias, {data.transactions.length} lançamentos</p>
      <div className="chips">
        <button type="button" className="primary" onClick={add}>Gravar exemplo</button>
        <button type="button" className="secondary" disabled={!last} onClick={() => last && store.commit({ delete: { transactions: [last.id] } }, 'Lançamento excluído')}>Excluir o último</button>
        <button type="button" className="secondary" onClick={() => setOpen(true)}>Abrir diálogo</button>
      </div>
      <CategorySelect categories={data.categories} value={category} onChange={setCategory} all meta={(id) => String(data.transactions.filter((t) => !id || t.categoryId === id).length || '')} />
      {open && (
        <Dialog title="Diálogo de exemplo" onClose={() => setOpen(false)}>
          <input className="field" aria-label="Descrição" placeholder="Ex.: Mercado" data-autofocus />
          <CategorySelect categories={data.categories} value={category} onChange={setCategory} inline />
          <div className="chips">
            {data.banks.map((b) => <Chip key={b.id} pressed={bankId === b.id} onClick={() => setBankId(b.id)}>{b.name}</Chip>)}
          </div>
          <div className="dialog-actions">
            <button type="button" className="secondary" onClick={() => setOpen(false)}>Cancelar</button>
            <button type="button" className="primary" onClick={() => setOpen(false)}>Salvar</button>
          </div>
        </Dialog>
      )}
    </section>
  )
}
