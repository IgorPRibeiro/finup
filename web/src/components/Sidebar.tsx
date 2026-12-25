import { bankBalance } from '../lib/changes.ts'
import { money } from '../lib/format.ts'
import { ROUTES, type RouteId } from '../lib/routes.ts'
import type { State } from '../lib/types.ts'
import { store } from '../store.ts'
import { Icon } from './Icon.tsx'

type Props = { route: RouteId; data: State; onNew: () => void }

export function Sidebar({ route, data, onNew }: Props) {
  const balances = data.banks.map((bank) => ({ ...bank, cents: bankBalance(data, bank.id) }))
  return (
    <aside className="glass side" aria-label="Menu">
      <div className="brand">
        <span className="brand-mark" aria-hidden="true">F</span>
        <span>Finup</span>
      </div>
      <button type="button" className="primary" onClick={onNew}>Novo lançamento</button>
      <nav aria-label="Navegação principal">
        {ROUTES.map((item) => (
          <a key={item.id} href={`#${item.id}`} aria-current={item.id === route ? 'page' : undefined} onClick={store.closeToast}>
            <Icon d={item.icon} />
            <span>{item.label}</span>
          </a>
        ))}
      </nav>
      <div className="side-banks">
        <span className="side-label">Saldo nos bancos</span>
        <span className="side-total tabular">{money(balances.reduce((sum, bank) => sum + bank.cents, 0))}</span>
        {balances.map((bank) => (
          <div key={bank.id} className="side-bank">
            <span className="dot" aria-hidden="true" style={{ background: bank.color }} />
            <span className="ellipsis">{bank.name}</span>
            <span className="tabular">{money(bank.cents)}</span>
          </div>
        ))}
      </div>
      <button type="button" className="link sign-out" onClick={store.signOut}>Sair</button>
    </aside>
  )
}
