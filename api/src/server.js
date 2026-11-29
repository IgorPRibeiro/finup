import { createServer } from 'node:http'
import { createHash, timingSafeEqual } from 'node:crypto'
import { mp4DurationSeconds } from './mp4.js'
import * as openrouter from './openrouter.js'

export const MAX_AUDIO_SECONDS = 15
const MAX_BODY_BYTES = 1_000_000 // 15 s of AAC is ~150 KB
const AUDIO_TYPES = new Set(['audio/mp4', 'audio/m4a', 'audio/x-m4a'])

const sha = (value) => createHash('sha256').update(value).digest()
const json = (res, status, body) => {
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' })
  res.end(JSON.stringify(body))
}
const todayInBrazil = () =>
  new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Sao_Paulo' }).format(new Date())

async function readBody(req) {
  const chunks = []
  let size = 0
  for await (const chunk of req) {
    size += chunk.length
    if (size > MAX_BODY_BYTES) return null
    chunks.push(chunk)
  }
  return Buffer.concat(chunks)
}

// ponytail: one shared bearer token for a single-user app; per-user auth when there are users.
export function createApp({ token, transcribe = openrouter.transcribe, extractEntry = openrouter.extractEntry }) {
  const expected = sha(`Bearer ${token}`)

  return createServer(async (req, res) => {
    try {
      // HEAD too: uptime monitors (UptimeRobot) probe with it; Node drops the body.
      if ((req.method === 'GET' || req.method === 'HEAD') && req.url === '/health') return json(res, 200, { ok: true })
      if (req.method !== 'POST' || req.url !== '/v1/voice-entries') return json(res, 404, { error: 'not_found' })
      if (!timingSafeEqual(sha(req.headers.authorization ?? ''), expected)) return json(res, 401, { error: 'unauthorized' })

      const mimeType = (req.headers['content-type'] ?? '').split(';')[0].trim().toLowerCase()
      if (!AUDIO_TYPES.has(mimeType)) return json(res, 415, { error: 'unsupported_media_type', accepted: [...AUDIO_TYPES] })

      const audio = await readBody(req)
      if (!audio) return json(res, 413, { error: 'audio_too_large' })
      const seconds = mp4DurationSeconds(audio)
      if (seconds === null) return json(res, 400, { error: 'invalid_audio' })
      if (seconds > MAX_AUDIO_SECONDS + 0.5) return json(res, 422, { error: 'audio_too_long', seconds, max: MAX_AUDIO_SECONDS })

      const transcript = await transcribe(audio, mimeType)
      const entry = await extractEntry(transcript, todayInBrazil())
      if (entry.kind === 'unknown' || !(entry.amount > 0)) {
        return json(res, 422, { error: 'not_an_entry', transcript })
      }
      return json(res, 200, {
        transcript,
        entry: { ...entry, amount: entry.amount.toFixed(2) },
      })
    } catch (error) {
      console.error(error)
      if (!res.headersSent) json(res, 502, { error: 'upstream_failed' })
    }
  })
}

if (import.meta.main) {
  for (const name of ['API_TOKEN', 'OPENROUTER_API_KEY']) {
    if (!process.env[name]) throw new Error(`${name} não configurado`)
  }
  const port = Number(process.env.PORT ?? 3000)
  createApp({ token: process.env.API_TOKEN }).listen(port, () => console.log(`finup-api :${port}`))
}
