import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createApp } from '../src/server.js'
import { mp4DurationSeconds } from '../src/mp4.js'

// Minimal MP4: ftyp + moov/mvhd (version 0) with the given duration.
function fakeM4a(seconds, timescale = 44100) {
  const box = (type, payload) => {
    const header = Buffer.alloc(8)
    header.writeUInt32BE(8 + payload.length)
    header.write(type, 4, 'latin1')
    return Buffer.concat([header, payload])
  }
  const mvhd = Buffer.alloc(100)
  mvhd.writeUInt32BE(timescale, 12)
  mvhd.writeUInt32BE(Math.round(seconds * timescale), 16)
  return Buffer.concat([box('ftyp', Buffer.from('M4A \0\0\0\0')), box('moov', box('mvhd', mvhd))])
}

test('mp4DurationSeconds reads mvhd and rejects garbage', () => {
  assert.equal(mp4DurationSeconds(fakeM4a(12.5)), 12.5)
  assert.equal(mp4DurationSeconds(fakeM4a(0)), null)
  assert.equal(mp4DurationSeconds(Buffer.from('not an mp4 at all')), null)
  assert.equal(mp4DurationSeconds(Buffer.alloc(0)), null)
})

async function withApp(deps, fn) {
  const server = createApp({ token: 'secret', ...deps }).listen(0)
  await new Promise((resolve) => server.once('listening', resolve))
  const url = `http://127.0.0.1:${server.address().port}`
  try {
    await fn(url)
  } finally {
    server.close()
  }
}

const post = (url, body, headers = {}) =>
  fetch(`${url}/v1/voice-entries`, {
    method: 'POST',
    body,
    headers: { Authorization: 'Bearer secret', 'Content-Type': 'audio/m4a', ...headers },
  })

const fakes = {
  transcribe: async () => 'gastei 15 reais hoje na padaria',
  extractEntry: async (_text, today) => ({ kind: 'expense', amount: 15, description: 'Padaria', date: today }),
}

test('turns a short audio into an expense entry', async () => {
  await withApp(fakes, async (url) => {
    const response = await post(url, fakeM4a(4))
    assert.equal(response.status, 200)
    const body = await response.json()
    assert.equal(body.transcript, 'gastei 15 reais hoje na padaria')
    assert.equal(body.entry.kind, 'expense')
    assert.equal(body.entry.amount, '15.00')
    assert.match(body.entry.date, /^\d{4}-\d{2}-\d{2}$/)
    assert.equal((await post(url, fakeM4a(4), { 'Content-Type': 'AUDIO/M4A' })).status, 200)
  })
})

test('rejects audio longer than 15 s without calling OpenRouter', async () => {
  let called = false
  await withApp({ ...fakes, transcribe: async () => { called = true } }, async (url) => {
    const response = await post(url, fakeM4a(16))
    assert.equal(response.status, 422)
    assert.equal((await response.json()).error, 'audio_too_long')
    assert.equal(called, false)
  })
})

test('requires the bearer token', async () => {
  await withApp(fakes, async (url) => {
    assert.equal((await post(url, fakeM4a(2), { Authorization: 'Bearer wrong' })).status, 401)
    assert.equal((await post(url, fakeM4a(2), { Authorization: '' })).status, 401)
  })
})

test('rejects non-audio, oversized and unreadable bodies', async () => {
  await withApp(fakes, async (url) => {
    assert.equal((await post(url, 'x', { 'Content-Type': 'text/plain' })).status, 415)
    assert.equal((await post(url, Buffer.alloc(1_000_001))).status, 413)
    assert.equal((await post(url, Buffer.from('garbage'))).status, 400)
    assert.equal((await post(url, fakeM4a(0))).status, 400)
  })
})

test('speech that is not an entry returns 422 with the transcript', async () => {
  const extractEntry = async () => ({ kind: 'unknown', amount: null, description: '', date: null })
  await withApp({ ...fakes, extractEntry }, async (url) => {
    const response = await post(url, fakeM4a(3))
    assert.equal(response.status, 422)
    assert.deepEqual(await response.json(), { error: 'not_an_entry', transcript: 'gastei 15 reais hoje na padaria' })
  })
})

test('OpenRouter failure becomes 502', async () => {
  const transcribe = async () => { throw new Error('boom') }
  await withApp({ ...fakes, transcribe }, async (url) => {
    assert.equal((await post(url, fakeM4a(3))).status, 502)
  })
})

test('health check is public', async () => {
  await withApp(fakes, async (url) => {
    assert.equal((await fetch(`${url}/health`)).status, 200)
    assert.equal((await fetch(`${url}/health`, { method: 'HEAD' })).status, 200, 'uptime monitors use HEAD')
  })
})
