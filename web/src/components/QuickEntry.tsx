import { useState, type FormEvent } from 'react'
import { money, todayISO } from '../lib/format.ts'
import { quickEntry } from '../lib/quickEntry.ts'
import type { State } from '../lib/types.ts'
import { store } from '../store.ts'
import { BankDialog } from './BankDialog.tsx'
import { TransactionDialog } from './TransactionDialog.tsx'
import { VoiceButton, type Review } from './VoiceButton.tsx'

/** Lançamento rápido por texto: "gastei 45 reais de Uber". */
export function QuickEntry({ data }: { data: State }) {
  const [text, setText] = useState('')
  const [addingBank, setAddingBank] = useState(false)
  const [review, setReview] = useState<Review | null>(null)

  function submit(event: FormEvent) {
    event.preventDefault()
    const entry = quickEntry(text, data.categories)
    if (!entry) return store.notify('Não encontrei o valor. Tente “gastei 45 reais de Uber”.')
    if ('ambiguous' in entry) return store.notify('Não sei qual número é o valor. Escreva com R$, como “R$ 15”.')
    const bank = data.banks.find((b) => b.main)
    if (!bank) return setAddingBank(true) // o texto fica para depois do cadastro
    const typed = text
    setText('')
    const saving = store.commit(
      {
        put: {
          transactions: [{ ...entry, id: crypto.randomUUID(), date: todayISO(), bankId: bank.id, source: 'Manual', isTransfer: false, transferSetByUser: false, dedupeKey: null }],
        },
      },
      `${entry.cents < 0 ? 'Gasto' : 'Receita'} de ${money(Math.abs(entry.cents))} em ${data.categories.find((c) => c.id === entry.categoryId)?.name}`,
    )
    // Sem gravar, o texto volta ao campo, a não ser que já haja outro sendo digitado.
    void saving.then((saved) => saved || setText((current) => current || typed))
  }

  return (
    <>
      <form className="quick" onSubmit={submit}>
        <input className="field" aria-label="Lançamento rápido" placeholder="Ex.: gastei 45 reais de Uber" maxLength={200} value={text} onChange={(event) => setText(event.target.value)} />
        <VoiceButton data={data} onNeedBank={() => setAddingBank(true)} onReview={setReview} />
        <button type="submit" className="secondary">Lançar</button>
      </form>
      {/* Fora do form: o envio do diálogo não pode virar um lançamento rápido. */}
      {review && <TransactionDialog data={data} {...review} onClose={() => setReview(null)} />}
      {addingBank && <BankDialog data={data} onClose={() => setAddingBank(false)} />}
    </>
  )
}
