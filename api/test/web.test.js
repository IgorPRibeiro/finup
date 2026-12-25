import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createApp } from '../src/server.js'
import { openDatabase } from '../src/db.js'
import { createAccount, createQueue } from '../src/auth.js'

const EMAIL = 'teste@exemplo.com'
const PASSWORD = 'senha-sintetica-123'
const SECRET = 'segredo-de-origem-sintetico-0123456789'

async function withWeb(fn, { insecureCookies = false, originSecret = SECRET, loginQueue } = {}) {
  const db = openDatabase(':memory:')
  await createAccount(db, EMAIL, PASSWORD)
  const clock = { time: Date.UTC(2026, 0, 1) }
  const server = createApp({ token: 'secret', db, insecureCookies, originSecret, loginQueue, now: () => clock.time }).listen(0)
  await new Promise((resolve) => server.once('listening', resolve))
  const url = `http://127.0.0.1:${server.address().port}`
  const call = (method, path, { body, cookie, headers } = {}) =>
    fetch(url + path, {
      method,
      body: body === undefined || typeof body === 'string' ? body : JSON.stringify(body),
      headers: { 'X-Origin-Secret': SECRET, ...(method !== 'GET' && { 'Content-Type': 'application/json' }), ...(cookie && { Cookie: cookie }), ...headers },
    })
  const login = (password = PASSWORD, headers, email = EMAIL) => call('POST', '/v1/session', { body: { email, password }, headers })
  const signIn = async () => (await login()).headers.get('set-cookie').split(';')[0]
  try {
    await fn({ call, login, signIn, clock, db })
  } finally {
    server.close()
  }
}

const bank = { id: 'b1', name: 'Banco Demo', type: 'Conta corrente', color: '#0A84FF', initialCents: 0, main: true }

test('rotas de dados exigem sessão', async () => {
  await withWeb(async ({ call }) => {
    for (const [method, path] of [['GET', '/v1/session'], ['GET', '/v1/state'], ['POST', '/v1/changes']]) {
      for (const cookie of [undefined, '__Host-finup=inventado']) {
        const response = await call(method, path, { cookie, body: method === 'POST' ? {} : undefined })
        assert.equal(response.status, 401, `${method} ${path}`)
        assert.deepEqual(await response.json(), { error: 'unauthorized' })
      }
    }
    // The iOS bearer token does not open the web data.
    assert.equal((await call('GET', '/v1/state', { headers: { Authorization: 'Bearer secret' } })).status, 401)
  })
})

test('login cria cookie protegido; o banco guarda só hashes', async () => {
  await withWeb(async ({ call, login, db }) => {
    const response = await login()
    assert.equal(response.status, 204)
    const [pair, ...flags] = response.headers.get('set-cookie').split('; ')
    assert.match(pair, /^__Host-finup=[A-Za-z0-9_-]{43}$/)
    assert.deepEqual(flags.sort(), ['HttpOnly', 'Max-Age=2592000', 'Path=/', 'SameSite=Strict', 'Secure'])
    const session = await call('GET', '/v1/session', { cookie: `outro=1; ${pair}` })
    assert.deepEqual(await session.json(), { email: EMAIL })
    const stored = JSON.stringify([db.prepare('SELECT * FROM sessions').all(), db.prepare('SELECT * FROM account').all()])
    assert.ok(!stored.includes(pair.split('=')[1]) && !stored.includes(PASSWORD))
  })
})

test('INSECURE_COOKIES usa o cookie de desenvolvimento', async () => {
  await withWeb(async ({ call, login }) => {
    const cookie = (await login()).headers.get('set-cookie')
    assert.match(cookie, /^finup=/)
    assert.ok(!cookie.includes('Secure'))
    const headers = { 'X-Origin-Secret': '' }
    assert.equal((await call('GET', '/v1/state', { cookie: cookie.split(';')[0], headers })).status, 200)
  }, { insecureCookies: true, originSecret: null })
})

test('senha errada, e-mail errado e corpo malformado', async () => {
  await withWeb(async ({ call, login }) => {
    for (const response of [await login('errada'), await login(PASSWORD, {}, 'outro@exemplo.com')]) {
      assert.equal(response.status, 401)
      assert.deepEqual(await response.json(), { error: 'invalid_credentials' })
      assert.equal(response.headers.get('set-cookie'), null)
    }
    for (const body of ['{', 'null', '{"email":1,"password":"x"}', `{"email":"${EMAIL}"}`]) {
      assert.equal((await call('POST', '/v1/session', { body })).status, 400, body)
    }
  })
})

test('sessão vencida dá 401', async () => {
  await withWeb(async ({ call, signIn, clock }) => {
    const cookie = await signIn()
    clock.time += 30 * 24 * 3600 * 1000 - 1
    assert.equal((await call('GET', '/v1/state', { cookie })).status, 200)
    clock.time += 1
    assert.equal((await call('GET', '/v1/state', { cookie })).status, 401)
  })
})

test('sair invalida a sessão no servidor', async () => {
  await withWeb(async ({ call, signIn }) => {
    const cookie = await signIn()
    const other = await signIn()
    const response = await call('DELETE', '/v1/session', { cookie })
    assert.equal(response.status, 204)
    assert.match(response.headers.get('set-cookie'), /^__Host-finup=;.*Max-Age=0/)
    assert.equal((await call('GET', '/v1/state', { cookie })).status, 401)
    assert.equal((await call('GET', '/v1/state', { cookie: other })).status, 200)
  })
})

test('trocar a senha encerra as sessões', async () => {
  await withWeb(async ({ call, login, signIn, db }) => {
    const cookie = await signIn()
    await createAccount(db, EMAIL, 'outra-senha-sintetica')
    assert.equal((await call('GET', '/v1/state', { cookie })).status, 401)
    assert.equal((await login()).status, 401)
    assert.equal((await login('outra-senha-sintetica')).status, 204)
  })
})

test('limite por visitante usa x-real-ip: um não bloqueia o outro', async () => {
  await withWeb(async ({ login, clock }) => {
    // Behind Vercel, X-Forwarded-For ends in Vercel's address: the same for everyone.
    const from = (ip) => ({ 'X-Real-IP': ip, 'X-Forwarded-For': `${ip}, 192.0.2.1` })
    for (let i = 0; i < 5; i++) assert.equal((await login('errada', from('203.0.113.1'))).status, 401)
    const blocked = await login(PASSWORD, from('203.0.113.1'))
    assert.equal(blocked.status, 429)
    assert.deepEqual(await blocked.json(), { error: 'too_many_attempts' })
    assert.equal((await login(PASSWORD, from('203.0.113.2'))).status, 204)
    clock.time += 15 * 60 * 1000
    assert.equal((await login(PASSWORD, from('203.0.113.1'))).status, 204)
  })
})

const webRoutes = [['POST', '/v1/session'], ['GET', '/v1/session'], ['DELETE', '/v1/session'], ['GET', '/v1/state'], ['POST', '/v1/changes']]

test('sem o segredo de origem as rotas da web não respondem', async () => {
  await withWeb(async ({ call, signIn, db }) => {
    const cookie = await signIn()
    for (const secret of ['', 'outro-segredo-sintetico-000000000000', `${SECRET}x`, '$ORIGIN_SECRET']) {
      for (const [method, path] of webRoutes) {
        const response = await call(method, path, {
          cookie, body: method === 'GET' ? undefined : { email: EMAIL, password: PASSWORD }, headers: { 'X-Origin-Secret': secret },
        })
        assert.equal(response.status, 403, `${method} ${path} ${secret}`)
        assert.deepEqual(await response.json(), { error: 'forbidden' })
      }
    }
    assert.equal(db.prepare('SELECT count(*) AS n FROM sessions').get().n, 1)
  })
})

test('segredo ausente ou curto na API fecha a web; /health segue', async () => {
  for (const originSecret of [undefined, '', '$ORIGIN_SECRET']) {
    await withWeb(async ({ call, login }) => {
      for (const secret of [SECRET, originSecret ?? '']) {
        assert.equal((await login(PASSWORD, { 'X-Origin-Secret': secret })).status, 403)
      }
      assert.equal((await call('GET', '/health')).status, 200)
    }, { originSecret: originSecret ?? null })
  }
})

const from = (ip) => ({ 'X-Real-IP': ip })

test('muitos visitantes errando não bloqueiam o dono', async () => {
  await withWeb(async ({ login }) => {
    for (let round = 0; round < 5; round++) {
      const statuses = await Promise.all(Array.from({ length: 12 }, (_, i) => login('errada', from(`198.51.100.${i}`)).then((r) => r.status)))
      assert.deepEqual(statuses, Array(12).fill(401))
    }
    assert.equal((await login('errada', from('198.51.100.0'))).status, 429)
    assert.equal((await login(PASSWORD, from('203.0.113.9'))).status, 204)
  })
})

test('IPv6 conta por /64; IPv4 mapeado continua por endereço', async () => {
  await withWeb(async ({ login }) => {
    const prefix = ['2001:db8:1:2::1', '2001:db8:1:2::2', '2001:0DB8:0001:0002:ffff::1', '2001:db8:1:2:a:b:c:d', '2001:db8:1:2::5']
    for (const ip of prefix) assert.equal((await login('errada', from(ip))).status, 401, ip)
    assert.equal((await login(PASSWORD, from('2001:db8:1:2::99'))).status, 429)
    assert.equal((await login(PASSWORD, from('2001:db8:1:3::1'))).status, 204)
    for (let i = 0; i < 5; i++) assert.equal((await login('errada', from('::ffff:192.0.2.1'))).status, 401)
    assert.equal((await login(PASSWORD, from('::ffff:192.0.2.2'))).status, 204)
  })
})

test('fila de login cheia devolve 429 sem contar o visitante', async () => {
  let full = true
  const loginQueue = { full: () => full, run: (work) => work() }
  await withWeb(async ({ login }) => {
    for (let i = 0; i < 8; i++) assert.equal((await login('errada', from('203.0.113.1'))).status, 429)
    full = false
    assert.equal((await login(PASSWORD, from('203.0.113.1'))).status, 204)
  }, { loginQueue })
})

test('só 2 senhas são conferidas por vez, com 20 na espera', async () => {
  const queue = createQueue()
  let running = 0
  let peak = 0
  const gates = []
  const work = async () => {
    peak = Math.max(peak, ++running)
    await new Promise((resolve) => gates.push(resolve))
    running--
  }
  const jobs = []
  while (!queue.full()) jobs.push(queue.run(work))
  assert.equal(jobs.length, 22)
  while (gates.length) {
    gates.shift()()
    await new Promise((resolve) => setImmediate(resolve))
  }
  await Promise.all(jobs)
  assert.equal(peak, 2)
  assert.equal(queue.full(), false)
})

test('escrita vinda de outro site é recusada', async () => {
  await withWeb(async ({ call, signIn }) => {
    const cookie = await signIn()
    const writes = [
      ['POST', '/v1/session', { email: EMAIL, password: PASSWORD }],
      ['DELETE', '/v1/session'],
      ['POST', '/v1/changes', { put: { banks: [bank] } }],
    ]
    for (const [method, path, body] of writes) {
      for (const site of ['cross-site', 'same-site', 'none']) {
        const response = await call(method, path, { cookie, body, headers: { 'Sec-Fetch-Site': site } })
        assert.equal(response.status, 403, `${method} ${path} ${site}`)
      }
      const form = await call(method, path, { cookie, body, headers: { 'Content-Type': 'text/plain' } })
      assert.equal(form.status, 415, `${method} ${path}`)
    }
    const state = await (await call('GET', '/v1/state', { cookie })).json() // session survived
    assert.deepEqual(state.banks, [])
    const same = await call('POST', '/v1/changes', { cookie, body: { put: { banks: [bank] } }, headers: { 'Sec-Fetch-Site': 'same-origin' } })
    assert.equal(same.status, 200)
  })
})

test('changes e state pela rede: skipped, erros sem eco e limites', async () => {
  await withWeb(async ({ call, signIn }) => {
    const cookie = await signIn()
    const tx = (id) => ({
      id, date: '2026-01-15', name: 'Mercado', categoryId: 'alim', bankId: 'b1', cents: -1234,
      source: 'Importado', isTransfer: false, transferSetByUser: false, dedupeKey: 'k1',
    })
    const ok = await call('POST', '/v1/changes', { cookie, body: { put: { banks: [bank], transactions: [tx('t1'), tx('t2')] } } })
    assert.equal(ok.status, 200)
    assert.deepEqual(await ok.json(), { skipped: ['t2'] })
    const state = await call('GET', '/v1/state', { cookie })
    assert.equal(state.headers.get('cache-control'), 'no-store')
    assert.deepEqual((await state.json()).transactions, [tx('t1')])

    for (const body of ['{"segredo', { put: { segredo: [] } }]) {
      const response = await call('POST', '/v1/changes', { cookie, body })
      assert.equal(response.status, 400)
      assert.deepEqual(await response.json(), { error: 'invalid_change' })
    }
    const huge = await call('POST', '/v1/changes', { cookie, body: ' '.repeat(2 * 1024 * 1024 + 1) })
    assert.equal(huge.status, 413)
    assert.deepEqual(await huge.json(), { error: 'too_large' })
    const many = await call('POST', '/v1/changes', { cookie, body: { delete: { transactions: Array(5001).fill('t1') } } })
    assert.equal(many.status, 413)
  })
})

test('create-user lê a senha da entrada padrão e não a imprime', () => {
  const dir = mkdtempSync(join(tmpdir(), 'finup-'))
  const run = (email, input) =>
    spawnSync(process.execPath, ['src/create-user.js', email], {
      input, encoding: 'utf8', cwd: new URL('..', import.meta.url), env: { ...process.env, DB_PATH: join(dir, 'finup.db') },
    })
  try {
    const ok = run(EMAIL, `${PASSWORD}\n`)
    assert.equal(ok.status, 0, ok.stderr)
    assert.ok(!(ok.stdout + ok.stderr).includes(PASSWORD))
    assert.notEqual(run(EMAIL, 'curta').status, 0)
    assert.notEqual(run('sem-arroba', PASSWORD).status, 0)
    const db = openDatabase(join(dir, 'finup.db'))
    assert.equal(db.prepare('SELECT email FROM account').get().email, EMAIL)
    db.close()
  } finally {
    rmSync(dir, { recursive: true })
  }
})
