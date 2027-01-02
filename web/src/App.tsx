import { lazy, Suspense, useEffect, useRef, useState, useSyncExternalStore } from 'react'
import { CursorLight } from './components/CursorLight.tsx'
import { NewTransaction } from './components/NewTransaction.tsx'
import { QuickEntry } from './components/QuickEntry.tsx'
import { Sidebar } from './components/Sidebar.tsx'
import { Toast } from './components/Toast.tsx'
import { todayISO } from './lib/format.ts'
import { heading, routeFrom } from './lib/routes.ts'
import { store, useStore } from './store.ts'
import { Home } from './views/Home.tsx'
import { Import } from './views/Import.tsx'
import { Ledger, type LedgerFilters } from './views/Ledger.tsx'
import { Limit } from './views/Limit.tsx'
import { Login } from './views/Login.tsx'
import { Manage } from './views/Manage.tsx'
import { Shopping } from './views/Shopping.tsx'

// Mostruário dos componentes em #dev, só em desenvolvimento: não entra no build.
const DevGallery = import.meta.env.DEV ? lazy(() => import('./views/DevGallery.tsx')) : null

const allOf = (month: string): LedgerFilters => ({ month, search: '', kind: '', bankId: '', categoryId: '' })

const subscribeHash = (listener: () => void) => {
  window.addEventListener('hashchange', listener)
  return () => window.removeEventListener('hashchange', listener)
}

export function App() {
  const { status, data, toast } = useStore()

  useEffect(() => void store.start(), [])
  // Quem acabou de entrar é levado ao título; numa recarga o foco fica onde está.
  const signedOut = useRef(false)
  if (status === 'signedOut') signedOut.current = true

  return (
    <>
      {status === 'signedOut' ? (
        <Login />
      ) : data ? (
        <Shell focusTitle={signedOut.current} />
      ) : (
        <main className="center">
          {status === 'offline' ? (
            <>
              <p role="alert">Não foi possível falar com o servidor.</p>
              <button type="button" className="secondary" onClick={store.start}>Tentar de novo</button>
            </>
          ) : (
            <p role="status">Carregando…</p>
          )}
        </main>
      )}
      <Toast toast={toast} onUndo={store.undo} onClose={store.closeToast} />
    </>
  )
}

function Shell({ focusTitle }: { focusTitle: boolean }) {
  const data = useStore().data!
  const hash = useSyncExternalStore(subscribeHash, () => window.location.hash)
  const route = routeFrom(hash)
  const { title, sub } = heading(route, new Date())
  // Decidido ao abrir: cadastrar o primeiro banco não troca o diálogo no meio.
  const [adding, setAdding] = useState<'bank' | 'transaction' | null>(null)
  // Ficam aqui para sobreviver à troca de tela.
  const [filters, setFilters] = useState(() => allOf(todayISO().slice(0, 7)))
  const openLedger = (month: string, patch?: Partial<LedgerFilters>) => {
    setFilters({ ...allOf(month), ...patch })
    window.location.hash = 'extrato'
  }
  const main = useRef<HTMLElement>(null)
  const title1 = useRef<HTMLHeadingElement>(null)
  const shown = useRef(route)

  useEffect(() => {
    if (focusTitle) title1.current?.focus({ preventScroll: true })
  }, [])

  useEffect(() => {
    document.title = `${title} | Finup`
    // Na troca de tela o foco vai para o título; na primeira carga fica onde está.
    if (shown.current !== route) title1.current?.focus()
    shown.current = route
  }, [route, title])

  return (
    <div className="app">
      <CursorLight />
      {/* Sem href="#conteudo": o endereço é a navegação. */}
      <button type="button" className="skip" onClick={() => main.current?.focus()}>Pular para o conteúdo</button>
      <div className="shell">
        <Sidebar route={route} data={data} onNew={() => setAdding(data.banks.length ? 'transaction' : 'bank')} />
        <main ref={main} tabIndex={-1}>
          <header>
            <div>
              <h1 ref={title1} id="titulo" tabIndex={-1}>{title}</h1>
              <span>{sub}</span>
            </div>
            {route === 'inicio' && <QuickEntry data={data} />}
            {/* No celular a barra de baixo não tem lugar para Sair. */}
            <button type="button" className="link sign-out-top" onClick={store.signOut}>Sair</button>
          </header>
          {route === 'inicio' && <Home data={data} onLedger={(patch) => openLedger(todayISO().slice(0, 7), patch)} />}
          {route === 'extrato' && <Ledger data={data} filters={filters} onChange={(patch) => setFilters({ ...filters, ...patch })} />}
          {route === 'importar' && <Import data={data} onImported={(month, bankId) => openLedger(month, { bankId })} />}
          {route === 'compras' && <Shopping data={data} />}
          {route === 'bancos' && <Manage data={data} />}
          {route === 'limite' && <Limit data={data} />}
          {DevGallery && hash === '#dev' && (
            <Suspense>
              <DevGallery />
            </Suspense>
          )}
        </main>
      </div>
      {adding && <NewTransaction data={data} needsBank={adding === 'bank'} onClose={() => setAdding(null)} />}
    </div>
  )
}
