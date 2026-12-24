// Voz pela web (cookie) e duração de MP4 fragmentado. Bytes montados aqui.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createApp } from '../src/server.js'
import { openDatabase } from '../src/db.js'
import { createAccount } from '../src/auth.js'
import { mp4DurationSeconds } from '../src/mp4.js'

const u32 = (...values) => Buffer.concat(values.map((v) => {
  const b = Buffer.alloc(4)
  b.writeUInt32BE(v)
  return b
}))
const box = (type, ...payload) => {
  const body = Buffer.concat(payload)
  return Buffer.concat([u32(8 + body.length), Buffer.from(type, 'latin1'), body])
}
const RATE = 48_000
const ftyp = box('ftyp', Buffer.from('iso5\0\0\0\0'))
const mvhd = (duration = 0) => box('mvhd', u32(0, 0, 0, 1000, duration), Buffer.alloc(80))
const trak = (id = 1, timescale = RATE) =>
  box('trak', box('tkhd', u32(0, 0, 0, id, 0, 0)), box('mdia', box('mdhd', u32(0, 0, 0, timescale, 0, 0))))
const moov = ({ duration = 0, trexDuration = 0 } = {}) =>
  box('moov', mvhd(duration), trak(), box('mvex', box('trex', u32(0, 1, 1, trexDuration, 0, 0))))
/** Um fragmento; `each` = duração por amostra no trun, `standard` no tfhd. */
const fragment = ({ samples = 0, each, standard, base, track = 1 }) => {
  const tfhd = standard === undefined ? box('tfhd', u32(0x020000, track)) : box('tfhd', u32(0x020008, track, standard))
  const tfdt = base === undefined ? [] : [box('tfdt', u32(0, base))]
  const trun = each === undefined
    ? box('trun', u32(0x000001, samples, 0))
    : box('trun', u32(0x000301, samples, 0, ...Array(samples).fill([each, 100]).flat()))
  return Buffer.concat([box('moof', box('traf', tfhd, ...tfdt, trun)), box('mdat', Buffer.alloc(4))])
}
const file = (...parts) => Buffer.concat([ftyp, ...parts])
/** `seconds` em fragmentos de 1 s, como o MediaRecorder. */
const recording = (seconds) =>
  file(moov(), ...Array.from({ length: seconds }, (_, i) => fragment({ samples: 47, each: 1024, base: i * 47 * 1024 })))
const near = (actual, expected) => assert.ok(Math.abs(actual - expected) < 0.01, `${actual} != ${expected}`)

test('fragmentado: soma a duração dos fragmentos (trun, tfhd ou trex)', () => {
  near(mp4DurationSeconds(recording(4)), (4 * 47 * 1024) / RATE)
  near(mp4DurationSeconds(file(moov(), fragment({ samples: 750, standard: 1024 }))), 16)
  near(mp4DurationSeconds(file(moov({ trexDuration: 1024 }), fragment({ samples: 750 }))), 16)
  // Sem tfdt soma; com salto no tfdt vale o intervalo; início deslocado não conta.
  near(mp4DurationSeconds(file(moov(), fragment({ samples: 1, each: RATE }), fragment({ samples: 1, each: RATE }))), 2)
  near(mp4DurationSeconds(file(moov(), fragment({ samples: 1, each: RATE, base: 0 }), fragment({ samples: 1, each: RATE, base: 60 * RATE }))), 61)
  near(mp4DurationSeconds(file(moov(), fragment({ samples: 1, each: RATE, base: 900 * RATE }))), 1)
})

test('fragmentado: um mvhd curto não esconde os fragmentos', () => {
  near(mp4DurationSeconds(file(moov({ duration: 1000 }), fragment({ samples: 750, each: 1024 }))), 16)
})

test('fragmentado: mvhd versão 1, como o Chrome, com duração zero ou desconhecida', () => {
  for (const duration of [u32(0, 0), u32(0xffffffff, 0xffffffff)]) {
    const v1 = box('mvhd', u32(0x01000000, 0, 0, 0, 0, 1000), duration, Buffer.alloc(80))
    const head = box('moov', v1, trak(), box('mvex', box('trex', u32(0, 1, 1, 0, 0, 0))))
    near(mp4DurationSeconds(file(head, fragment({ samples: 750, each: 1024 }))), 16)
    assert.equal(mp4DurationSeconds(file(head)), null)
  }
})

test('fragmentado: duração zero ou desconhecida não passa', () => {
  const cases = {
    'sem fragmentos': file(moov()),
    'sem fragmentos, mvhd desconhecido': file(moov({ duration: 0xffffffff })),
    'sem duração em lugar nenhum': file(moov(), fragment({ samples: 750 })),
    'zero': file(moov(), fragment({ samples: 0 })),
    'um fragmento sem duração no meio': file(moov(), fragment({ samples: 1, each: RATE }), fragment({ samples: 750 })),
    'trilha desconhecida': file(moov(), fragment({ samples: 1, each: RATE, track: 9 })),
    'cortado no fim': recording(3).subarray(0, -3),
    'sobra depois do último box': Buffer.concat([recording(1), Buffer.from('xx')]),
    'trun maior que o box': file(moov(), box('moof', box('traf', box('tfhd', u32(0x020000, 1)), box('trun', u32(0x000100, 500)))), box('mdat')),
  }
  for (const [name, buffer] of Object.entries(cases)) assert.equal(mp4DurationSeconds(buffer), null, name)
})

const EMAIL = 'teste@exemplo.com'
const PASSWORD = 'senha-sintetica-123'
const SECRET = 'segredo-de-origem-sintetico-0123456789'

async function withApp(fn, { originSecret = SECRET } = {}) {
  const db = openDatabase(':memory:')
  await createAccount(db, EMAIL, PASSWORD)
  const calls = []
  const server = createApp({
    token: 'secret', db, originSecret,
    transcribe: async () => (calls.push(1), 'gastei 15 reais'),
    extractEntry: async () => ({ kind: 'expense', amount: 15, description: 'Padaria', date: '2026-01-15' }),
  }).listen(0)
  await new Promise((resolve) => server.once('listening', resolve))
  const url = `http://127.0.0.1:${server.address().port}`
  const login = await fetch(`${url}/v1/session`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Origin-Secret': originSecret }, body: JSON.stringify({ email: EMAIL, password: PASSWORD }),
  })
  const cookie = login.headers.get('set-cookie').split(';')[0]
  const voice = (headers, body = recording(3)) =>
    fetch(`${url}/v1/voice-entries`, { method: 'POST', body, headers: { 'Content-Type': 'audio/mp4;codecs=mp4a.40.2', 'X-Origin-Secret': originSecret, ...headers } })
  try {
    await fn({ voice, cookie, calls, url })
  } finally {
    server.close()
  }
}

const same = { 'Sec-Fetch-Site': 'same-origin' }

test('voz aceita a sessão da web vinda da própria página', async () => {
  await withApp(async ({ voice, cookie }) => {
    const response = await voice({ Cookie: cookie, ...same })
    assert.equal(response.status, 200)
    assert.equal((await response.json()).entry.amount, '15.00')
  })
})

test('voz com cookie recusa outro site e a falta de Sec-Fetch-Site', async () => {
  await withApp(async ({ voice, cookie, calls }) => {
    for (const headers of [{}, { 'Sec-Fetch-Site': 'cross-site' }, { 'Sec-Fetch-Site': 'same-site' }, { 'Sec-Fetch-Site': 'none' }]) {
      const response = await voice({ Cookie: cookie, ...headers })
      assert.equal(response.status, 403, JSON.stringify(headers))
      assert.deepEqual(await response.json(), { error: 'forbidden' })
    }
    assert.equal(calls.length, 0)
  })
})

test('voz sem sessão válida dá 401; Bearer errado não cai no cookie', async () => {
  await withApp(async ({ voice, cookie, calls, url }) => {
    assert.equal((await voice(same)).status, 401)
    assert.equal((await voice({ Cookie: '__Host-finup=inventado', ...same })).status, 401)
    assert.equal((await voice({ Cookie: cookie, Authorization: 'Bearer errado', ...same })).status, 401)
    await fetch(`${url}/v1/session`, { method: 'DELETE', headers: { Cookie: cookie, 'Content-Type': 'application/json', 'X-Origin-Secret': SECRET } })
    assert.equal((await voice({ Cookie: cookie, ...same })).status, 401)
    assert.equal(calls.length, 0)
    // O app iOS segue só com o Bearer, sem Sec-Fetch-Site.
    assert.equal((await voice({ Authorization: 'Bearer secret' })).status, 200)
  })
})

test('voz por cookie exige o segredo de origem; com Bearer não', async () => {
  await withApp(async ({ voice, cookie, calls }) => {
    const response = await voice({ Cookie: cookie, ...same, 'X-Origin-Secret': '' })
    assert.equal(response.status, 403)
    assert.equal(calls.length, 0)
    assert.equal((await voice({ Authorization: 'Bearer secret', 'X-Origin-Secret': '' })).status, 200)
  })
})

test('gravação do navegador com mais de 15 s é recusada antes de transcrever', async () => {
  await withApp(async ({ voice, cookie, calls }) => {
    const long = await voice({ Cookie: cookie, ...same }, recording(20))
    assert.equal(long.status, 422)
    assert.equal((await long.json()).error, 'audio_too_long')
    assert.equal((await voice({ Cookie: cookie, ...same }, file(moov()))).status, 400)
    assert.equal(calls.length, 0)
  })
})
