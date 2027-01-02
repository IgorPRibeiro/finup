import assert from 'node:assert/strict'
import { test } from 'node:test'
import { api, ApiError, type Api } from '../src/lib/api.ts'
import { createStore } from '../src/lib/store.ts'
import { state, tx } from './fixtures.ts'

function fake(send: Api['send'] = async () => ({ skipped: [] })): Api {
  return {
    session: async () => ({ email: 'demo@example.com' }),
    signIn: async () => {},
    signOut: async () => {},
    load: async () => state(),
    send,
  }
}
const ids = (store: ReturnType<typeof createStore>) => store.snapshot().data!.transactions.map((t) => t.id)
const offline: Api['send'] = async () => { throw new TypeError('offline') }

test('gravar aparece na hora e Desfazer envia a mudança inversa', async () => {
  const sent: unknown[] = []
  const store = createStore(fake(async (changes) => (sent.push(changes), { skipped: [] })))
  await store.start()
  const saving = store.commit({ put: { transactions: [tx('t3')] } }, 'Gasto adicionado')
  assert.deepEqual(ids(store), ['t1', 't2', 't3'])
  await saving
  await store.undo()
  assert.deepEqual(ids(store), ['t1', 't2'])
  assert.deepEqual(sent[1], { delete: { transactions: ['t3'] } })
})

test('falha sem rede volta ao estado anterior, avisa e não oferece Desfazer', async () => {
  const api = fake(offline)
  const store = createStore(api)
  await store.start()
  api.load = async () => { throw new TypeError('offline') }
  await store.commit({ delete: { transactions: ['t1'] } }, 'Lançamento excluído')
  assert.deepEqual(ids(store), ['t1', 't2'])
  assert.match(store.snapshot().toast!.text, /Não foi possível salvar/)
  assert.equal(store.snapshot().toast!.undo, undefined)
})

test('falha numa gravação preserva a seguinte', async () => {
  let calls = 0
  const store = createStore(fake(async () => {
    if (++calls === 1) throw new ApiError(400, 'invalid_change')
    return { skipped: [] }
  }))
  await store.start()
  store.commit({ put: { transactions: [tx('t3')] } })
  await store.commit({ put: { transactions: [tx('t4')] } })
  assert.deepEqual(ids(store), ['t1', 't2', 't4'])
})

test('sessão vencida ao gravar volta para Entrar e apaga os dados da memória', async () => {
  const store = createStore(fake(async () => { throw new ApiError(401, 'unauthorized') }))
  await store.start()
  await store.commit({ delete: { transactions: ['t1'] } })
  assert.equal(store.snapshot().status, 'signedOut')
  assert.equal(store.snapshot().data, null)
})

test('commit informa se gravou', async () => {
  const api = fake()
  const store = createStore(api)
  await store.start()
  assert.equal(await store.commit({ put: { transactions: [tx('t3')] } }), true)
  api.send = offline
  api.load = async () => { throw new TypeError('offline') }
  assert.equal(await store.commit({ put: { transactions: [tx('t4')] } }), false)
  assert.deepEqual(ids(store), ['t1', 't2', 't3'])
})

test('estado da API antiga, sem `shopping`, vira lista vazia', async (t) => {
  const { shopping: _, ...old } = state()
  t.mock.method(globalThis, 'fetch', async () => Response.json(old))
  assert.deepEqual((await api.load()).shopping, [])
})
