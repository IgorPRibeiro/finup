// "Gastos do mês": acumulado com o ritmo do orçamento, ou por dia com o limite.
import { useState, type KeyboardEvent, type PointerEvent } from 'react'
import { money, MONTHS } from '../lib/format.ts'
import { cumulative, dailySpent, spentOn, weekSpent } from '../lib/summary.ts'
import type { State } from '../lib/types.ts'
import { Chip } from './Chip.tsx'

const HEIGHT = 240 // do viewBox do SVG (largura 300)
const STEPS = [10, 20, 50, 100, 200, 250, 500, 1000, 2000, 2500, 5000, 10000, 20000, 50000, 100000] // reais

/** Curva monótona: não desce abaixo nem passa dos valores dos pontos. */
function curve(points: [number, number][]): string {
  if (points.length < 2) return points.length ? `M${points[0]!.join(' ')}` : ''
  const slopes = points.slice(1).map((q, i) => (q[1] - points[i]![1]) / (q[0] - points[i]![0]))
  const tangents = points.map((_, i) => {
    if (i === 0) return slopes[0]!
    if (i === points.length - 1) return slopes.at(-1)!
    const a = slopes[i - 1]!, b = slopes[i]!
    return a * b <= 0 ? 0 : (2 * a * b) / (a + b)
  })
  return `M${points[0]!.join(' ')}` + points.slice(1).map((q, i) => {
    const p = points[i]!, d = (q[0] - p[0]) / 3
    return `C${[p[0] + d, p[1] + tangents[i]! * d, q[0] - d, q[1] - tangents[i + 1]! * d, q[0], q[1]].map((n) => n.toFixed(2)).join(' ')}`
  }).join('')
}

export function SpendingChart({ data, today }: { data: State; today: string }) {
  const [mode, setMode] = useState<'acum' | 'dia'>('acum')
  const [picked, setPicked] = useState(0) // 0 = hoje
  const [table, setTable] = useState(false)

  const month = today.slice(0, 7)
  const monthName = MONTHS[Number(month.slice(5)) - 1]!
  const todayDay = Number(today.slice(8))
  const all = dailySpent(data, month)
  const daily = all.slice(0, todayDay)
  const total = cumulative(daily)
  const budget = data.settings.monthBudgetCents
  const limit = data.settings.dailyLimitCents
  const accumulated = mode === 'acum'
  const columns = accumulated ? all.length : todayDay

  const peak = Math.max(100, ...(accumulated ? [...total, budget] : [...daily, limit]))
  const step = 100 * (STEPS.find((s) => peak / (s * 100) <= 5) ?? Math.ceil(peak / 500))
  const top = Math.ceil(peak / step) * step
  const ticks = Array.from({ length: top / step + 1 }, (_, i) => i * step)
  // Estornos podem deixar o valor negativo; no desenho ele encosta na base.
  const height = (cents: number) => (Math.max(0, cents) / top) * 100
  const center = (day: number) => ((day - 0.5) / columns) * 100

  const day = picked >= 1 && picked <= todayDay ? picked : todayDay
  const value = accumulated ? total[day - 1]! : daily[day - 1]!
  const names = data.transactions.filter((t) => !t.isTransfer && t.cents < 0 && t.date === `${month}-${String(day).padStart(2, '0')}`).map((t) => t.name)
  const over = accumulated ? budget > 0 && value > (budget / all.length) * day : limit > 0 && value > limit
  const diff = value - Math.round((budget / all.length) * day)
  const note = accumulated
    ? budget ? `${money(Math.abs(diff))} ${diff > 0 ? 'acima' : 'abaixo'} do ritmo do orçamento` : 'Sem orçamento definido'
    : `${names.join(', ') || 'Nenhum gasto'}${over ? ', acima do limite' : ''}`
  const dayText = `${day} de ${monthName}${day === todayDay ? ', hoje' : ''}`

  const points = total.map((v, i): [number, number] => [center(i + 1) * 3, HEIGHT - (height(v) / 100) * HEIGHT])
  const line = curve(points)
  const labels = accumulated
    ? [1, 5, 10, 15, 20, 25, all.length]
    : daily.map((_, i) => i + 1).filter((d) => d === 1 || d % 2 === 0)
  const legend = accumulated
    ? budget ? `Ritmo para fechar em ${money(budget)}` : 'Sem orçamento definido'
    : limit ? `Limite de ${money(limit)} por dia` : 'Sem limite diário'

  const pick = (next: number) => setPicked(Math.max(1, Math.min(todayDay, next)))
  function onKeyDown(event: KeyboardEvent) {
    const next = { ArrowRight: day + 1, ArrowUp: day + 1, ArrowLeft: day - 1, ArrowDown: day - 1, Home: 1, End: todayDay }[event.key]
    if (next === undefined) return
    event.preventDefault()
    pick(next)
  }
  function onPointer(event: PointerEvent<HTMLDivElement>) {
    const box = event.currentTarget.getBoundingClientRect()
    pick(Math.ceil(((event.clientX - box.left) / box.width) * columns))
  }

  return (
    <section className="glass chart-card" aria-labelledby="t-gastos">
      <div className="chart-head">
        <h2 id="t-gastos">Gastos do mês</h2>
        <div className="chips" role="group" aria-label="Tipo de gráfico">
          <Chip pressed={accumulated} onClick={() => setMode('acum')}>Acumulado</Chip>
          <Chip pressed={!accumulated} onClick={() => setMode('dia')}>Por dia</Chip>
        </div>
      </div>
      <div className="chart-summary">
        <div className="chart-value">
          <span className="small">{dayText}</span>
          <strong className="tabular">{money(value)}</strong>
          <span className={over ? 'small warning' : 'small'}>{note}</span>
        </div>
        <dl className="tabular">
          <div><dt>Hoje</dt><dd>{money(spentOn(data, today))}</dd></div>
          <div><dt>Semana</dt><dd>{money(weekSpent(data, today))}</dd></div>
        </dl>
      </div>
      <div className="chart">
        <div className="chart-y tabular" aria-hidden="true">
          {ticks.map((t) => <span key={t} style={{ bottom: `${(t / top) * 100}%` }}>{(t / 100).toLocaleString('pt-BR')}</span>)}
        </div>
        <div
          className="chart-plot"
          role="slider"
          tabIndex={0}
          aria-label={`${accumulated ? 'Gasto acumulado' : 'Gasto por dia'} em ${monthName}. Use as setas para mudar o dia`}
          aria-valuemin={1}
          aria-valuemax={todayDay}
          aria-valuenow={day}
          aria-valuetext={`${dayText}: ${money(value)}. ${note}`}
          onKeyDown={onKeyDown}
          onPointerMove={onPointer}
          onPointerDown={onPointer}
          onPointerLeave={(event) => event.pointerType === 'mouse' && setPicked(0)}
        >
          {ticks.map((t) => <div key={t} className="chart-grid" aria-hidden="true" style={{ bottom: `${(t / top) * 100}%` }} />)}
          {accumulated ? (
            <>
              <div className="chart-guide mark" aria-hidden="true" style={{ left: `${center(day)}%` }} />
              <svg className="reveal mark" viewBox={`0 0 300 ${HEIGHT}`} preserveAspectRatio="none" aria-hidden="true">
                <defs>
                  <linearGradient id="g-area" x1="0" y1="0" x2="0" y2="1">
                    <stop offset="0" stopColor="#8FB4FF" stopOpacity="0.5" />
                    <stop offset="1" stopColor="#8FB4FF" stopOpacity="0" />
                  </linearGradient>
                </defs>
                {budget > 0 && <path className="chart-pace" d={`M0 ${HEIGHT}L300 ${HEIGHT - (budget / top) * HEIGHT}`} />}
                <path fill="url(#g-area)" d={`${line}L${points.at(-1)![0]} ${HEIGHT}L${points[0]![0]} ${HEIGHT}Z`} />
                <path className="chart-line" d={line} />
              </svg>
              <span className="chart-dot mark" aria-hidden="true" style={{ left: `${center(day)}%`, top: `${100 - height(value)}%` }} />
            </>
          ) : (
            <>
              {daily.map((v, i) => (
                <div
                  key={i}
                  className={`chart-bar mark grow${limit && v > limit ? ' over' : ''}`}
                  aria-hidden="true"
                  style={{ left: `${((i + 0.16) / columns) * 100}%`, width: `${(0.68 / columns) * 100}%`, height: `${Math.max(1, height(v))}%`, opacity: i + 1 === day ? 1 : 0.72 }}
                />
              ))}
              {limit > 0 && <div className="chart-limit mark" aria-hidden="true" style={{ bottom: `${(limit / top) * 100}%` }} />}
            </>
          )}
        </div>
        <span />
        <div className="chart-x tabular" aria-hidden="true">
          {labels.map((d) => <span key={d} style={{ left: `${center(d)}%` }}>{d}</span>)}
        </div>
      </div>
      <div className="chart-foot">
        <span className="chart-legend"><span className="mark" aria-hidden="true" />{legend}</span>
        <button type="button" className="link" aria-expanded={table} aria-controls="tabela" onClick={() => setTable(!table)}>
          {table ? 'Ocultar tabela' : 'Ver em tabela'}
        </button>
      </div>
      <div id="tabela">
        {table && (
          <table className="chart-table tabular">
            <caption className="sr-only">Gastos por dia em {monthName}</caption>
            <thead><tr><th scope="col">Dia</th><th scope="col">Gasto</th><th scope="col">Acumulado</th></tr></thead>
            <tbody>
              {daily.map((v, i) => (
                <tr key={i}><th scope="row">{i + 1} {monthName.slice(0, 3)}</th><td>{money(v)}</td><td>{money(total[i]!)}</td></tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
    </section>
  )
}
