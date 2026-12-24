// O único ponto que lê GET /v1/state e grava por POST /v1/changes.
// A tela mostra o que o servidor confirmou mais o que ainda está na fila; se um envio
// falha, ele sai da fila e a tela volta sozinha ao que era.
import { ApiError, type Api } from './api.ts'
import { apply, invert, withoutSkipped } from './changes.ts'
import type { Changes, State, Toast } from './types.ts'

export type Snapshot = {
  status: 'loading' | 'signedOut' | 'ready' | 'offline'
  email: string
  data: State | null
  toast: Toast | null
}

export function createStore(api: Api) {
  let snapshot: Snapshot = { status: 'loading', email: '', data: null, toast: null }
  let confirmed: State | null = null
  let pending: Changes[] = []
  let queue: Promise<unknown> = Promise.resolve()
  let session = 0 // respostas de uma sessão encerrada são ignoradas
  const listeners = new Set<() => void>()

  function set(patch: Partial<Snapshot>) {
    snapshot = { ...snapshot, ...patch, data: confirmed && pending.reduce(apply, confirmed) }
    listeners.forEach((listener) => listener())
  }

  function leave() {
    session++
    confirmed = null
    pending = []
    set({ status: 'signedOut', email: '', toast: null })
  }

  const expired = (error: unknown) => error instanceof ApiError && error.status === 401

  async function start() {
    set({ status: 'loading' })
    try {
      const { email } = await api.session()
      confirmed = await api.load()
      set({ status: 'ready', email })
    } catch (error) {
      if (expired(error)) leave()
      else set({ status: 'offline' })
    }
  }

  async function send(changes: Changes, mine: number): Promise<boolean> {
    if (mine !== session) return false
    try {
      const { skipped } = await api.send(changes)
      if (mine !== session) return false
      confirmed = apply(confirmed!, withoutSkipped(changes, skipped))
      pending = pending.filter((item) => item !== changes)
      set({})
      return true
    } catch (error) {
      if (mine !== session) return false
      if (expired(error)) {
        leave()
        return false
      }
      pending = pending.filter((item) => item !== changes)
      set({ toast: { text: 'Não foi possível salvar. A alteração foi revertida.' } })
      // A resposta pode ter se perdido depois de o servidor gravar: confere, se houver rede.
      const fresh = await api.load().catch(() => null)
      if (fresh && mine === session) {
        confirmed = fresh
        set({})
      }
      return false
    }
  }

  /** Aplica na hora e envia em ordem. Com `text`, mostra o aviso com "Desfazer". Resolve com "gravou?". */
  function commit(changes: Changes, text?: string): Promise<boolean> {
    if (!snapshot.data) return Promise.resolve(false)
    const undo = invert(snapshot.data, changes)
    pending.push(changes)
    set({ toast: text ? { text, undo } : null })
    const mine = session
    const saved = queue.then(() => send(changes, mine))
    queue = saved
    return saved
  }

  return {
    subscribe(listener: () => void) {
      listeners.add(listener)
      return () => void listeners.delete(listener)
    },
    snapshot: () => snapshot,
    start,
    commit,
    undo: () => (snapshot.toast?.undo ? commit(snapshot.toast.undo) : queue),
    closeToast: () => set({ toast: null }),
    notify: (text: string) => set({ toast: { text } }),
    /** Erros de credencial sobem para a tela Entrar. */
    async signIn(email: string, password: string) {
      await api.signIn(email, password)
      await start()
    },
    async signOut() {
      await queue
      try {
        await api.signOut()
        leave()
      } catch (error) {
        if (expired(error)) leave()
        else set({ toast: { text: 'Não foi possível sair. Tente de novo.' } })
      }
    },
  }
}
export type Store = ReturnType<typeof createStore>
