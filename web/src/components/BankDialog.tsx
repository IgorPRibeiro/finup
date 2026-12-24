import { useState } from 'react'
import { bankChanges } from '../lib/changes.ts'
import { amountText, plural } from '../lib/format.ts'
import { parseCents } from '../lib/quickEntry.ts'
import type { Bank, BankType, State } from '../lib/types.ts'
import { store } from '../store.ts'
import { Choices, ColorPicker, Field, FormDialog, type FormError } from './Form.tsx'

const TYPES: BankType[] = ['Conta corrente', 'Conta digital', 'Poupança', 'Cartão de crédito', 'Dinheiro']
const MAX_ITEMS = 5000 // teto da API por chamada

/** Sem `bank`, cadastra; o primeiro banco vira o principal. */
export function BankDialog({ data, bank, onClose }: { data: State; bank?: Bank; onClose: () => void }) {
  const [type, setType] = useState<BankType>(bank?.type ?? 'Conta corrente')
  const [color, setColor] = useState(bank?.color ?? '#0A84FF')

  const others = data.banks.filter((b) => b.id !== bank?.id)
  const heir = others.find((b) => b.main) ?? others[0]
  const moved = data.transactions.filter((t) => t.bankId === bank?.id)

  function save(form: FormData): FormError | void {
    const name = String(form.get('name')).trim()
    if (!name) return { message: 'Informe o nome.', field: 'name' }
    if (others.some((b) => b.name.toLocaleLowerCase('pt-BR') === name.toLocaleLowerCase('pt-BR'))) return { message: 'Já existe um banco com esse nome. Escolha outro.', field: 'name' }
    const typed = String(form.get('initial')).trim()
    const initialCents = typed ? parseCents(typed) : 0
    if (initialCents === null) return { message: 'Informe um valor como 1.234,56.', field: 'initial' }
    const saved: Bank = { id: bank?.id ?? crypto.randomUUID(), name, type, color, initialCents, main: bank?.main ?? !data.banks.length }
    const changes = bankChanges(data, saved)
    if (!changes) return { message: 'Mudar o tipo altera lançamentos demais para uma gravação só.' }
    void store.commit(changes, bank ? `${name}: alterações salvas` : `${name} adicionado`)
  }

  function remove(): FormError | void {
    if (moved.length + 2 > MAX_ITEMS) return { message: `Este banco tem ${moved.length} lançamentos, mais do que dá para mover de uma vez.` }
    void store.commit(
      {
        delete: { banks: [bank!.id] },
        put: { banks: bank!.main ? [{ ...heir!, main: true }] : [], transactions: moved.map((t) => ({ ...t, bankId: heir!.id })) },
      },
      'Banco excluído',
    )
  }

  function makeMain() {
    void store.commit({ put: { banks: data.banks.map((b) => ({ ...b, main: b.id === bank!.id })) } }, `${bank!.name} agora é o banco principal`)
    onClose()
  }

  return (
    <FormDialog
      title={bank ? 'Editar banco' : 'Adicionar banco'}
      onClose={onClose}
      onSave={save}
      remove={bank && heir ? { confirm: `Excluir ${bank.name}?${moved.length ? ` ${plural(moved.length, 'lançamento passa', 'lançamentos passam')} para ${heir.name}.` : ''}`, run: remove } : undefined}
    >
      {!data.banks.length && <p>Cadastre o primeiro banco para começar. Ele será o principal.</p>}
      <Field label="Nome do banco" name="name" defaultValue={bank?.name} placeholder="Ex.: Banco Demo" maxLength={60} data-autofocus />
      <Choices label="Tipo" value={type} options={TYPES.map((t) => [t, t])} onChange={setType} />
      <Field label="Saldo inicial (R$)" name="initial" defaultValue={amountText(bank?.initialCents ?? 0)} placeholder="0,00" inputMode="decimal" />
      <ColorPicker value={color} onChange={setColor} />
      {bank && !bank.main && <button type="button" className="link start" onClick={makeMain}>Tornar banco principal</button>}
    </FormDialog>
  )
}
