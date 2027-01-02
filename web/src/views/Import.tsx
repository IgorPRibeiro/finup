import { useEffect, useRef, useState, type ChangeEvent } from 'react'
import { CategorySelect } from '../components/CategorySelect.tsx'
import { Chip } from '../components/Chip.tsx'
import { FirstBank } from '../components/FirstBank.tsx'
import { Icon } from '../components/Icon.tsx'
import { dayLabel, money, plural, signedMoney, todayISO } from '../lib/format.ts'
import { importChanges, ImportError, importErrorMessage, MAX_FILE_BYTES, planImport, readStatement, signsLookInverted } from '../lib/import/index.ts'
import { cardBankIds, isRefund } from '../lib/transfers.ts'
import type { State, Transaction } from '../lib/types.ts'
import { store } from '../store.ts'

type Statement = Awaited<ReturnType<typeof readStatement>>
type Plan = Awaited<ReturnType<typeof planImport>> & { bankId: string; inverted: boolean }

type Props = { data: State; onImported: (month: string, bankId: string) => void }

export function Import({ data, onImported }: Props) {
  if (!data.banks.length) return <FirstBank data={data}>O extrato precisa de um banco para entrar.</FirstBank>
  return <Importer data={data} onImported={onImported} />
}

// Chaves que sobrevivem a um novo planejamento (os ids mudam), para não perder as
// categorias revisadas; lançamentos idênticos contam pela ordem.
function rowKeys(rows: Transaction[]): string[] {
  const seen = new Map<string, number>()
  return rows.map((t) => {
    const key = `${t.date}|${Math.abs(t.cents)}|${t.name}` // sem o sinal, que pode ser invertido
    seen.set(key, (seen.get(key) ?? 0) + 1)
    return `${key}|${seen.get(key)}`
  })
}

function Importer({ data, onImported }: Props) {
  const [picked, setPicked] = useState('')
  const [statement, setStatement] = useState<Statement | null>(null)
  const [plan, setPlan] = useState<Plan | null>(null)
  const [categories, setCategories] = useState<Record<string, string>>({})
  const [error, setError] = useState('')
  const [sending, setSending] = useState(false)
  const [inverted, setInverted] = useState(false)
  const [reading, setReading] = useState(false)
  const latest = useRef(0) // só o último arquivo escolhido vale
  const mounted = useRef(true)
  useEffect(() => {
    mounted.current = true
    return () => void (mounted.current = false)
  }, [])
  const input = useRef<HTMLInputElement>(null)
  const bank = data.banks.find((b) => b.id === picked) ?? data.banks.find((b) => b.main) ?? data.banks[0]!
  const today = todayISO()

  // Trocar de banco muda as chaves de repetido; mudança nos dados também.
  useEffect(() => {
    // Durante o envio os dados já incluem as linhas: a revisão fica como estava.
    if (!statement || sending) return
    let current = true
    void planImport(data, bank.id, statement.transactions, inverted)
      .then((result) => current && setPlan({ ...result, bankId: bank.id, inverted }))
    return () => void (current = false)
  }, [statement, bank.id, data, sending, inverted])

  function discard() {
    setStatement(null)
    setPlan(null)
    setCategories({})
    setError('')
    setInverted(false)
  }

  const explain = (failure: unknown) => setError(failure instanceof ImportError ? importErrorMessage(failure) : 'Não foi possível ler o arquivo.')

  async function read(event: ChangeEvent<HTMLInputElement>) {
    const file = event.target.files?.[0]
    event.target.value = '' // permite escolher o mesmo arquivo de novo
    if (!file) return
    discard()
    const turn = ++latest.current
    const current = () => mounted.current && turn === latest.current
    setReading(true)
    try {
      if (file.size > MAX_FILE_BYTES) throw new ImportError('fileTooLarge')
      const result = await readStatement(new Uint8Array(await file.arrayBuffer()), file.name, todayISO())
      if (current()) setStatement(result)
    } catch (failure) {
      if (current()) explain(failure)
    }
    if (current()) setReading(false)
  }

  const ready = plan && plan.bankId === bank.id ? plan : null
  const keys = rowKeys(ready?.rows ?? [])
  // No celular a revisão nasce abaixo da dobra: vai até ela uma vez por arquivo.
  const review = useRef<HTMLElement>(null)
  const revealed = useRef<Statement | null>(null)
  useEffect(() => {
    if (!ready || revealed.current === statement) return
    revealed.current = statement
    if (matchMedia('(max-width: 700px), (max-height: 500px) and (pointer: coarse)').matches) review.current?.scrollIntoView({ behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' })
  }, [ready, statement])
  const isCard = cardBankIds(data).has(bank.id)
  const fitting = (cents: number, name: string) => {
    const kind = cents < 0 || isRefund(cents, name, isCard) ? 'gasto' : 'receita'
    return data.categories.filter((c) => c.kind === 'ambos' || c.kind === kind)
  }
  // Uma categoria escolhida antes de inverter pode não servir para o novo sinal.
  const rows = ready?.rows.map((row, i) => {
    const chosen = fitting(row.cents, row.name).find((c) => c.id === categories[keys[i]!])
    return { ...row, categoryId: chosen?.id ?? row.categoryId }
  }) ?? []
  const suspicious = statement ? signsLookInverted(statement.transactions, isCard) : false

  const bill = statement?.bill
  const summary = ready
    ? `${plural(rows.length, 'lançamento novo', 'lançamentos novos')} para ${bank.name}.` +
      (ready.duplicates > 0 ? ` ${plural(ready.duplicates, 'repetido ignorado', 'repetidos ignorados')}.` : '') +
      (ready.inverted ? ' Sinais invertidos.' : '') +
      (bill && bill.statedCents === bill.readCents ? ' A soma confere com o total da fatura.' : '')
    : ''

  // O total vem com o sinal do app (fatura a pagar é negativa); na tela, como na fatura.
  const billed = (cents: number) => money(0 - cents)

  // Só sai da tela depois de gravar; falhando, a revisão fica.
  async function confirm() {
    let changes
    try {
      changes = importChanges(data, rows)
    } catch (failure) {
      return explain(failure)
    }
    setSending(true)
    const saved = await store.commit(changes, plural(rows.length, 'lançamento importado', 'lançamentos importados'))
    if (!mounted.current) return
    setSending(false)
    if (saved) onImported(rows.map((r) => r.date).sort().at(-1)!.slice(0, 7), bank.id)
  }

  return (
    <>
      <section className="glass import-card">
        <div className="form-field">
          <span id="t-banco">Para qual banco vai o extrato</span>
          <div className="chips" role="group" aria-labelledby="t-banco">
            {data.banks.map((b) => (
              <Chip key={b.id} pressed={b.id === bank.id} disabled={sending} onClick={() => { setPicked(b.id); setInverted(false) }}>{b.name}</Chip>
            ))}
          </div>
        </div>
        <label className="drop">
          <Icon d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8zM14 3v5h5M12 11v6M9.5 14.5 12 17l2.5-2.5" size={32} width={1.8} />
          <span className="drop-title">Escolher arquivo OFX, CSV ou PDF</span>
          <span className="row-sub">No CSV, use colunas de data, descrição e valor. Em PDF, por enquanto só a fatura do cartão Itaú</span>
          <input ref={input} type="file" accept=".ofx,.qfx,.csv,.pdf,application/pdf" disabled={sending || reading} onChange={read} />
        </label>
        {/* Sempre na página, para o leitor de tela anunciar. */}
        <span className={reading ? 'row-sub' : 'sr-only'} role="status">{reading ? 'Lendo o arquivo…' : ''}</span>
        {error && <p className="form-error" role="alert">{error}</p>}
      </section>

      {/* Sempre na página: o leitor de tela anuncia quando a revisão fica pronta. */}
      <span className="sr-only" role="status">{summary}</span>

      {ready && (
        <section ref={review} className="glass import-card" aria-labelledby="t-revisao">
          <div>
            <h2 id="t-revisao">Revise antes de importar</h2>
            <span className="row-sub">{summary}</span>
          </div>
          {bill && bill.statedCents !== bill.readCents && (
            <p className="warning">
              Os lançamentos desta fatura somam {billed(bill.statedCents)}, mas só consegui ler {billed(bill.readCents)}. Confira antes de importar.
            </p>
          )}
          {statement?.account?.isCard && !isCard && (
            <p className="warning">O arquivo parece ser de cartão de crédito, mas {bank.name} não está cadastrado como cartão.</p>
          )}
          {rows.length > 0 && (suspicious || ready.inverted) && (
            <div className="signs">
              <p className="warning">
                {ready.inverted
                  ? 'Sinais invertidos no arquivo inteiro. Nada foi salvo ainda.'
                  : 'Quase tudo veio como entrada. Num cartão, compra costuma ser saída.'}
              </p>
              <button type="button" className="secondary" disabled={sending} onClick={() => setInverted(!ready.inverted)}>
                {ready.inverted ? 'Voltar ao sinal do arquivo' : 'Inverter sinais'}
              </button>
            </div>
          )}
          <ul className="review">
            {rows.map((row, i) => {
              const key = keys[i]!
              return (
                <li key={row.id}>
                  <span className="row-text">
                    <span className="row-title">{row.name}</span>
                    <span className="row-sub">{dayLabel(row.date, today)}</span>
                  </span>
                  <div className="review-category">
                    <CategorySelect
                      categories={fitting(row.cents, row.name)}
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
            <button type="button" className="secondary" disabled={sending} onClick={() => { discard(); input.current?.focus() }}>Descartar</button>
            {rows.length > 0 && (
              <button type="button" className="primary" disabled={sending || ready.inverted !== inverted} onClick={confirm}>
                {sending ? 'Importando…' : `Importar ${plural(rows.length, 'lançamento', 'lançamentos')}`}
              </button>
            )}
          </div>
        </section>
      )}
    </>
  )
}
