import { useEffect, useRef, useState, type ChangeEvent } from 'react'
import { CategorySelect } from '../components/CategorySelect.tsx'
import { Chip } from '../components/Chip.tsx'
import { FirstBank } from '../components/FirstBank.tsx'
import { Icon } from '../components/Icon.tsx'
import { dayLabel, plural, signedMoney, todayISO } from '../lib/format.ts'
import { importChanges, ImportError, importErrorMessage, MAX_FILE_BYTES, parseStatement, planImport } from '../lib/import/index.ts'
import { cardBankIds, isRefund } from '../lib/transfers.ts'
import type { State, Transaction } from '../lib/types.ts'
import { store } from '../store.ts'

type Statement = ReturnType<typeof parseStatement>
type Plan = Awaited<ReturnType<typeof planImport>> & { bankId: string }

type Props = { data: State; onImported: (month: string, bankId: string) => void }

export function Import({ data, onImported }: Props) {
  if (!data.banks.length) return <FirstBank data={data}>O extrato precisa de um banco para entrar.</FirstBank>
  return <Importer data={data} onImported={onImported} />
}

// Chave que sobrevive à troca de banco, para não perder as categorias revisadas.
const rowKey = (t: Transaction) => `${t.date}|${t.cents}|${t.name}`

function Importer({ data, onImported }: Props) {
  const [picked, setPicked] = useState('')
  const [statement, setStatement] = useState<Statement | null>(null)
  const [plan, setPlan] = useState<Plan | null>(null)
  const [categories, setCategories] = useState<Record<string, string>>({})
  const [error, setError] = useState('')
  const input = useRef<HTMLInputElement>(null)
  const bank = data.banks.find((b) => b.id === picked) ?? data.banks.find((b) => b.main) ?? data.banks[0]!
  const today = todayISO()

  // Trocar de banco muda as chaves de repetido; mudança nos dados também.
  useEffect(() => {
    if (!statement) return
    let current = true
    void planImport(data, bank.id, statement.transactions).then((result) => current && setPlan({ ...result, bankId: bank.id }))
    return () => void (current = false)
  }, [statement, bank.id, data])

  function discard() {
    setStatement(null)
    setPlan(null)
    setCategories({})
    setError('')
  }

  const explain = (failure: unknown) => setError(failure instanceof ImportError ? importErrorMessage(failure) : 'Não foi possível ler o arquivo.')

  async function read(event: ChangeEvent<HTMLInputElement>) {
    const file = event.target.files?.[0]
    event.target.value = '' // permite escolher o mesmo arquivo de novo
    if (!file) return
    discard()
    try {
      if (file.size > MAX_FILE_BYTES) throw new ImportError('fileTooLarge')
      setStatement(parseStatement(new Uint8Array(await file.arrayBuffer()), file.name, todayISO()))
    } catch (failure) {
      explain(failure)
    }
  }

  const ready = plan && plan.bankId === bank.id ? plan : null
  const rows = ready?.rows.map((row) => ({ ...row, categoryId: categories[rowKey(row)] ?? row.categoryId })) ?? []
  const isCard = cardBankIds(data).has(bank.id)

  function confirm() {
    try {
      const changes = importChanges(data, rows)
      void store.commit(changes, plural(rows.length, 'lançamento importado', 'lançamentos importados'))
      onImported(rows.map((r) => r.date).sort().at(-1)!.slice(0, 7), bank.id)
    } catch (failure) {
      explain(failure)
    }
  }

  return (
    <>
      <section className="glass import-card">
        <div className="form-field">
          <span id="t-banco">Para qual banco vai o extrato</span>
          <div className="chips" role="group" aria-labelledby="t-banco">
            {data.banks.map((b) => (
              <Chip key={b.id} pressed={b.id === bank.id} onClick={() => setPicked(b.id)}>{b.name}</Chip>
            ))}
          </div>
        </div>
        <label className="drop">
          <Icon d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8zM14 3v5h5M12 11v6M9.5 14.5 12 17l2.5-2.5" size={32} width={1.8} />
          <span className="drop-title">Escolher arquivo OFX ou CSV</span>
          <span className="row-sub">No CSV, use colunas de data, descrição e valor</span>
          <input ref={input} type="file" accept=".ofx,.qfx,.csv" onChange={read} />
        </label>
        {error && <p className="form-error" role="alert">{error}</p>}
      </section>

      {ready && (
        <section className="glass import-card" aria-labelledby="t-revisao">
          <div>
            <h2 id="t-revisao">Revise antes de importar</h2>
            <span className="row-sub" role="status">
              {plural(rows.length, 'lançamento novo', 'lançamentos novos')} para {bank.name}.
              {ready.duplicates > 0 && ` ${plural(ready.duplicates, 'repetido ignorado', 'repetidos ignorados')}.`}
            </span>
          </div>
          {statement?.account?.isCard && !isCard && (
            <p className="warning">O arquivo parece ser de cartão de crédito, mas {bank.name} não está cadastrado como cartão.</p>
          )}
          <ul className="review">
            {rows.map((row) => {
              const expense = row.cents < 0 || isRefund(row.cents, row.name, isCard)
              const key = rowKey(row)
              return (
                <li key={row.id}>
                  <span className="row-text">
                    <span className="row-title">{row.name}</span>
                    <span className="row-sub">{dayLabel(row.date, today)}</span>
                  </span>
                  <div className="review-category">
                    <CategorySelect
                      categories={data.categories.filter((c) => c.kind === 'ambos' || c.kind === (expense ? 'gasto' : 'receita'))}
                      value={row.categoryId}
                      onChange={(id) => setCategories({ ...categories, [key]: id })}
                    />
                  </div>
                  <span className={row.cents > 0 ? 'tx-amount tabular positive' : 'tx-amount tabular'}>{signedMoney(row.cents)}</span>
                </li>
              )
            })}
          </ul>
          <div className="dialog-actions">
            <button type="button" className="secondary" onClick={() => { discard(); input.current?.focus() }}>Descartar</button>
            {rows.length > 0 && (
              <button type="button" className="primary" onClick={confirm}>Importar {plural(rows.length, 'lançamento', 'lançamentos')}</button>
            )}
          </div>
        </section>
      )}
    </>
  )
}
