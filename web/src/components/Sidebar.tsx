import { Fragment } from 'react'
import { bankBalance } from '../lib/changes.ts'
import { money } from '../lib/format.ts'
import { ROUTES, type RouteId } from '../lib/routes.ts'
import type { State } from '../lib/types.ts'
import { store } from '../store.ts'
import { Icon } from './Icon.tsx'

type Props = { route: RouteId; data: State; onNew: () => void }

// Fecha o menu do + antes de agir: o foco volta ao + e o diálogo o devolve ali.
const closeAddMenu = () => document.getElementById('menu-adicionar')?.hidePopover()

export function Sidebar({ route, data, onNew }: Props) {
  const balances = data.banks.map((bank) => ({ ...bank, cents: bankBalance(data, bank.id) }))
  return (
    <aside className="glass side" aria-label="Menu">
      <div className="brand">
        <span className="brand-mark" aria-hidden="true">F</span>
        <span>Finup</span>
      </div>
      <button type="button" className="primary new-entry" onClick={onNew}>Novo lançamento</button>
      <nav aria-label="Navegação principal">
        {ROUTES.map((item) => {
          // Na barra do celular sobra só a primeira palavra; o leitor de tela ouve o nome inteiro.
          const [short, ...rest] = item.label.split(' ')
          return (
            <Fragment key={item.id}>
              {/* Só na barra do celular, no meio dos quatro destinos. */}
              {item.id === 'importar' && (
                <button type="button" className="add-button" aria-label="Adicionar" popoverTarget="menu-adicionar">
                  <Icon d="M12 5v14M5 12h14" size={26} width={2.6} />
                </button>
              )}
              <a className={`to-${item.id}`} href={`#${item.id}`} aria-label={rest.length ? item.label : undefined} aria-current={item.id === route ? 'page' : undefined} onClick={store.closeToast}>
                <Icon d={item.icon} />
                <span>{short}{rest.length > 0 && <span className="rest"> {rest.join(' ')}</span>}</span>
              </a>
            </Fragment>
          )
        })}
      </nav>
      <div id="menu-adicionar" className="add-menu" popover="auto" role="group" aria-label="Adicionar" onToggle={(event) => event.newState === 'open' && event.currentTarget.querySelector('button')?.focus()}>
        <button type="button" onClick={() => { closeAddMenu(); onNew() }}>
          <Icon d="M12 5v14M5 12h14" />
          Novo lançamento
        </button>
        <a href="#importar" onClick={() => { closeAddMenu(); store.closeToast() }}>
          <Icon d={ROUTES.find((item) => item.id === 'importar')!.icon} />
          Importar extrato
        </a>
        <a href="#compras" onClick={() => { closeAddMenu(); store.closeToast() }}>
          <Icon d={ROUTES.find((item) => item.id === 'compras')!.icon} />
          Lista de compras
        </a>
      </div>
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
