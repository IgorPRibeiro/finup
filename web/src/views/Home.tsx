import { CategoryRing } from '../components/CategoryRing.tsx'
import { SpendingChart } from '../components/SpendingChart.tsx'
import { TransactionList } from '../components/TransactionList.tsx'
import { money, newestFirst, todayISO } from '../lib/format.ts'
import { monthSummary, spentOn } from '../lib/summary.ts'
import type { State } from '../lib/types.ts'
import { FirstBank } from '../components/FirstBank.tsx'

type Props = { data: State; onLedger: (filters?: { categoryId: string; kind: 'gasto' }) => void }

export function Home({ data, onLedger }: Props) {
  if (!data.banks.length) return <FirstBank data={data}>O saldo, os gastos do mês e o limite diário aparecem aqui.</FirstBank>
  return <Dashboard data={data} onLedger={onLedger} />
}

function Dashboard({ data, onLedger }: Props) {
  const today = todayISO()
  const month = today.slice(0, 7)
  const summary = monthSummary(data, month)

  return (
    <>
      <div className="columns">
        <div className="home-main">
          <section className="glass month-card">
            <div>
              <span>Saldo do mês</span>
              <strong className="tabular">{money(summary.balanceCents)}</strong>
            </div>
            <dl className="tabular">
              <div><dt>Receitas</dt><dd className="positive">{money(summary.incomeCents)}</dd></div>
              <div><dt>Gastos</dt><dd className="negative">{money(summary.spentCents)}</dd></div>
            </dl>
          </section>
          <SpendingChart data={data} today={today} />
        </div>
        <div className="home-side">
          <LimitCard limit={data.settings.dailyLimitCents} spent={spentOn(data, today)} />
          <section className="glass ring-card">
            <div className="card-head">
              <h2>Por categoria</h2>
              <a className="link" href="#bancos">Gerenciar</a>
            </div>
            <CategoryRing data={data} month={month} onPick={(categoryId) => onLedger({ categoryId, kind: 'gasto' })} />
          </section>
        </div>
      </div>
      <section className="glass card">
        <div className="card-head">
          <h2>Últimos lançamentos</h2>
          <button type="button" className="link" onClick={() => onLedger()}>Ver extrato</button>
        </div>
        <TransactionList data={data} list={newestFirst(data.transactions).slice(0, 5)} empty="Nenhum lançamento ainda." />
      </section>
    </>
  )
}

function LimitCard({ limit, spent }: { limit: number; spent: number }) {
  return (
    <section className="glass limit-card">
      <div className="card-head">
        <h2>Limite diário</h2>
        <a className="link" href="#limite">{limit ? 'Ajustar' : 'Definir'}</a>
      </div>
      {limit ? (
        <>
          <div className="limit-left">
            <span>{spent > limit ? 'Passou do limite hoje' : 'Ainda pode gastar hoje'}</span>
            <strong className="tabular">{money(Math.abs(limit - spent))}</strong>
          </div>
          <LimitBar limit={limit} spent={spent} />
        </>
      ) : (
        <span className="row-sub">Defina um valor para acompanhar o gasto do dia.</span>
      )}
    </section>
  )
}

export function LimitBar({ limit, spent }: { limit: number; spent: number }) {
  const percent = limit ? Math.round((Math.max(0, spent) / limit) * 100) : 0
  return (
    <>
      <div className="bar" aria-hidden="true">
        <div style={{ width: `${Math.min(100, percent)}%`, background: spent > limit ? '#ff453a' : percent >= 80 ? '#ff9f0a' : '#30d158' }} />
      </div>
      <span className="small tabular">{limit ? `${money(spent)} de ${money(limit)} gastos hoje (${percent}%)` : 'Defina um valor para acompanhar o gasto do dia.'}</span>
    </>
  )
}
