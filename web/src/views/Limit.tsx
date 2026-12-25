import { useState, type FocusEvent, type FormEvent } from 'react'
import { amountText, money, MONTHS, todayISO } from '../lib/format.ts'
import { parseCents } from '../lib/quickEntry.ts'
import { spentOn, suggestedDailyLimit } from '../lib/summary.ts'
import type { Settings, State } from '../lib/types.ts'
import { store } from '../store.ts'
import { LimitBar } from './Home.tsx'

export function Limit({ data }: { data: State }) {
  const [error, setError] = useState<keyof Settings | ''>('')
  const today = todayISO()
  const { settings } = data
  const suggestion = suggestedDailyLimit(data, today)
  const month = MONTHS[Number(today.slice(5, 7)) - 1]!

  function save(patch: Partial<Settings>) {
    void store.commit({ settings: { ...settings, ...patch } }, 'Limite atualizado')
  }

  // Grava ao sair do campo, não a cada tecla.
  function onBlur(key: keyof Settings) {
    return (event: FocusEvent<HTMLInputElement>) => {
      const text = event.target.value.trim()
      const cents = text ? parseCents(text) : 0
      if (cents === null || cents < 0) return setError(key)
      setError('')
      if (cents !== settings[key]) save({ [key]: cents })
    }
  }

  const field = (key: keyof Settings, label: string) => (
    <label className="form-field">
      <span>{label}</span>
      {/* A chave recria o campo quando o valor salvo muda (Desfazer, sugestão). */}
      <input key={settings[key]} className="field big" inputMode="decimal" placeholder="0,00" defaultValue={amountText(settings[key])} aria-invalid={error === key} aria-describedby={error === key ? 'erro-limite' : undefined} onBlur={onBlur(key)} />
    </label>
  )

  return (
    <section className="glass limit-view">
      <form
        className="form-row"
        onSubmit={(event: FormEvent) => {
          event.preventDefault()
          ;(document.activeElement as HTMLElement).blur()
        }}
      >
        {field('dailyLimitCents', 'Limite por dia (R$)')}
        {field('monthBudgetCents', 'Orçamento do mês (R$)')}
        <button type="submit" hidden />
      </form>
      {error && <p id="erro-limite" className="form-error" role="alert">Informe um valor como 1.234,56, ou deixe vazio.</p>}
      <div className="limit-progress">
        <LimitBar limit={settings.dailyLimitCents} spent={spentOn(data, today)} />
      </div>
      <div className="suggestion">
        <span>
          {suggestion
            ? `Para fechar ${month} dentro do orçamento, gaste até ${money(suggestion.cents)} ${suggestion.days === 1 ? 'no dia que resta' : `por dia nos ${suggestion.days} dias restantes`}.`
            : 'Defina um orçamento do mês para ver a sugestão.'}
        </span>
        <button type="button" className="secondary" disabled={!suggestion} onClick={() => suggestion && save({ dailyLimitCents: suggestion.cents })}>Usar sugestão</button>
      </div>
    </section>
  )
}
