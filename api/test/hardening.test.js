import { test } from 'node:test'
import assert from 'node:assert/strict'
import { chmodSync, mkdtempSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createAccount, openSession } from '../src/auth.js'
import { openDatabase } from '../src/db.js'
import { createApp } from '../src/server.js'
import * as openrouter from '../src/openrouter.js'

const EMAIL = 'teste@exemplo.com'
const PASSWORD = 'senha-sintetica-123'

test('login em andamento com a senha antiga não cria sessão depois da troca', async () => {
  const db = openDatabase(':memory:')
  await createAccount(db, EMAIL, PASSWORD)
  const pending = openSession(db, EMAIL, PASSWORD, Date.now()) // already read the account
  db.prepare("UPDATE account SET passwordHash = 'trocado'").run()
  assert.equal(await pending, null)
  assert.equal(db.prepare('SELECT count(*) AS n FROM sessions').get().n, 0)
})

test('o banco só é legível pelo dono, mesmo se já existia aberto', () => {
  const dir = mkdtempSync(join(tmpdir(), 'finup-'))
  const path = join(dir, 'finup.db')
  try {
    openDatabase(path).close()
    assert.equal(statSync(path).mode & 0o777, 0o600)
    chmodSync(path, 0o644)
    for (const suffix of ['-wal', '-shm']) writeFileSync(path + suffix, '', { mode: 0o644 })
    const db = openDatabase(path)
    for (const suffix of ['', '-wal', '-shm']) assert.equal(statSync(path + suffix, { throwIfNoEntry: false })?.mode & 0o077 || 0, 0, suffix)
    db.close()
  } finally {
    rmSync(dir, { recursive: true })
  }
})

// Fala, resposta do provedor e texto do modelo nunca vão para o log.
const SECRET_TEXT = 'gastei 987 reais no sintetico'
const providerFailures = {
  'erro HTTP': () => new Response(`{"error":"${SECRET_TEXT}"}`, { status: 429 }),
  'resposta que não é JSON': () => new Response(SECRET_TEXT, { status: 200 }),
  'modelo responde texto': (url) => Response.json(url.endsWith('transcriptions') ? { text: 'ok' } : { choices: [{ message: { content: SECRET_TEXT } }] }),
}

for (const [name, provider] of Object.entries(providerFailures)) {
  test(`log da voz sem conteúdo: ${name}`, async (t) => {
    const realFetch = globalThis.fetch
    const logged = []
    t.mock.method(console, 'error', (...args) => logged.push(args))
    t.mock.method(globalThis, 'fetch', (url, init) =>
      String(url).startsWith('https://openrouter.ai') ? Promise.resolve(provider(String(url))) : realFetch(url, init))
    const server = createApp({ token: 'secret', transcribe: openrouter.transcribe, extractEntry: openrouter.extractEntry }).listen(0)
    await new Promise((resolve) => server.once('listening', resolve))
    try {
      const response = await fetch(`http://127.0.0.1:${server.address().port}/v1/voice-entries`, {
        method: 'POST', body: m4a(), headers: { Authorization: 'Bearer secret', 'Content-Type': 'audio/mp4' },
      })
      assert.equal(response.status, 502)
      assert.deepEqual(await response.json(), { error: 'upstream_failed' })
      const line = logged.map((args) => args.map(String).join(' ')).join('\n')
      assert.ok(line.startsWith('voice failed '), line)
      assert.ok(!line.includes('sintetico') && !line.includes('987'), line)
      if (name === 'erro HTTP') assert.match(line, /429/)
    } finally {
      server.close()
    }
  })
}

/** Um M4A mínimo de 2 s, só com o cabeçalho que a API lê. */
function m4a() {
  const box = (type, body) => {
    const head = Buffer.alloc(8)
    head.writeUInt32BE(8 + body.length)
    head.write(type, 4, 'latin1')
    return Buffer.concat([head, body])
  }
  const mvhd = Buffer.alloc(100)
  mvhd.writeUInt32BE(1000, 12)
  mvhd.writeUInt32BE(2000, 16)
  return Buffer.concat([box('ftyp', Buffer.from('M4A \0\0\0\0')), box('moov', box('mvhd', mvhd))])
}
