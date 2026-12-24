import { useState } from 'react'
import { amountText, money, todayISO } from '../lib/format.ts'
import { parseCents } from '../lib/quickEntry.ts'
import type { Draft } from '../lib/voice.ts'
import type { Category, State, Transaction } from '../lib/types.ts'
import { store } from '../store.ts'
import { CategorySelect } from './CategorySelect.tsx'
import { Chip } from './Chip.tsx'
import { Field, FormDialog, Group, type FormError } from './Form.tsx'

type Kind = 'gasto' | 'receita'

type Props = {
  data: State
  transaction?: Transaction
  /** Preenchimento de um lançamento novo (voz), para revisar antes de salvar. */
  draft?: Draft
  /** O que foi ouvido, mostrado na revisão. */
  heard?: string
  onClose: () => void
}

/** Sem `transaction`, cria um lançamento manual no banco principal. Exige ao menos um banco. */
export function TransactionDialog({ data, transaction, draft, heard, onClose }: Props) {
  const initial = transaction ?? draft
  const originalKind: Kind = initial && initial.cents > 0 ? 'receita' : 'gasto'
  // A categoria que o lançamento já tem vale mesmo que não combine (um estorno, por exemplo).
  const fitting = (kind: Kind) => data.categories.filter((c: Category) => c.kind === 'ambos' || c.kind === kind || (kind === originalKind && c.id === initial?.categoryId))

  const [kind, setKind] = useState(originalKind)
  const [categoryId, setCategoryId] = useState(initial?.categoryId ?? fitting(originalKind)[0]!.id)
  const [bankId, setBankId] = useState(transaction?.bankId ?? (data.banks.find((b) => b.main) ?? data.banks[0]!).id)
  const [isTransfer, setTransfer] = useState(transaction?.isTransfer ?? false)

  function changeKind(next: Kind) {
    setKind(next)
    if (!fitting(next).some((c) => c.id === categoryId)) setCategoryId(fitting(next)[0]!.id)
  }

  function save(form: FormData): FormError | void {
    const value = Math.abs(parseCents(String(form.get('value'))) ?? 0)
    if (!value) return { message: 'Informe um valor maior que zero, como 45,90.', field: 'value' }
    const date = String(form.get('date'))
    if (!/^\d{4}-\d\d-\d\d$/.test(date)) return { message: 'Escolha uma data.', field: 'date' }
    const marked = isTransfer !== (transaction?.isTransfer ?? false)
    const saved: Transaction = {
      id: transaction?.id ?? crypto.randomUUID(),
      date,
      name: String(form.get('name')).trim() || data.categories.find((c) => c.id === categoryId)!.name,
      categoryId,
      bankId,
      cents: kind === 'gasto' ? -value : value,
      source: transaction?.source ?? 'Manual',
      isTransfer,
      transferSetByUser: marked || (transaction?.transferSetByUser ?? false),
      dedupeKey: transaction?.dedupeKey ?? null,
    }
    const done = `${transaction ? 'atualizad' : 'adicionad'}${kind === 'gasto' ? 'o' : 'a'}`
    void store.commit({ put: { transactions: [saved] } }, `${kind === 'gasto' ? 'Gasto' : 'Receita'} de ${money(value)} ${done}`)
  }

  function remove() {
    void store.commit({ delete: { transactions: [transaction!.id] } }, 'Lançamento excluído')
  }

  return (
    <FormDialog
      title={transaction ? 'Editar lançamento' : 'Novo lançamento'}
      onClose={onClose}
      onSave={save}
      remove={transaction && { confirm: 'Excluir este lançamento?', run: remove }}
    >
      {heard && <p>Ouvi “{heard}”. Confira antes de salvar.</p>}
      <div className="segmented" role="group" aria-label="Tipo">
        <button type="button" className="expense" aria-pressed={kind === 'gasto'} onClick={() => changeKind('gasto')}>Gasto</button>
        <button type="button" className="income" aria-pressed={kind === 'receita'} onClick={() => changeKind('receita')}>Receita</button>
      </div>
      <Field label="Valor (R$)" name="value" className="big" inputMode="decimal" placeholder="0,00" defaultValue={amountText(Math.abs(initial?.cents ?? 0))} data-autofocus />
      <div className="form-row">
        <Field label="Descrição" name="name" placeholder="Ex.: Mercado" maxLength={200} defaultValue={initial?.name} />
        <Field label="Data" name="date" type="date" defaultValue={initial?.date ?? todayISO()} />
      </div>
      <Group label="Categoria" className="">
        <CategorySelect categories={fitting(kind)} value={categoryId} onChange={setCategoryId} inline />
      </Group>
      <Group label="Banco">
        {data.banks.map((b) => (
          <Chip key={b.id} pressed={b.id === bankId} onClick={() => setBankId(b.id)}>{b.name}</Chip>
        ))}
      </Group>
      <label className="check">
        <input type="checkbox" checked={isTransfer} onChange={(event) => setTransfer(event.target.checked)} />
        <span>Transferência ou pagamento de fatura<small>Fica fora dos totais de receita e gasto.</small></span>
      </label>
    </FormDialog>
  )
}
