import { createServer } from 'node:http'
import { createHash, timingSafeEqual } from 'node:crypto'
import { mp4DurationSeconds } from './mp4.js'
import * as openrouter from './openrouter.js'
import { backupDatabase, lockDatabase } from './backup.js'
import { applyChanges, DB_PATH, InvalidChange, openDatabase, readState, TooLarge } from './db.js'
import { closeSession, createLimiter, createQueue, MAX_PASSWORD, openSession, SESSION_SECONDS, sessionEmail } from './auth.js'

export const MAX_AUDIO_SECONDS = 15
const MAX_BODY_BYTES = 1_000_000 // 15 s of AAC is ~150 KB
const MAX_JSON_BYTES = 2 * 1024 * 1024 // same as nginx's client_max_body_size
const MAX_LOGIN_BYTES = 10_000
const AUDIO_TYPES = new Set(['audio/mp4', 'audio/m4a', 'audio/x-m4a'])
// Also keeps out the literal '$ORIGIN_SECRET' that Vercel sends when the variable is missing.
const MIN_ORIGIN_SECRET = 32

const sha = (value) => createHash('sha256').update(value).digest()
const json = (res, status, body) => {
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' })
  res.end(JSON.stringify(body))
}
const todayInBrazil = () =>
  new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Sao_Paulo' }).format(new Date())

const mediaType = (req) => (req.headers['content-type'] ?? '').split(';')[0].trim().toLowerCase()

async function readBody(req, max = MAX_BODY_BYTES) {
  const chunks = []
  let size = 0
  for await (const chunk of req) {
    size += chunk.length
    if (size > max) return null
    chunks.push(chunk)
  }
  return Buffer.concat(chunks)
}

// The web app's routes: cookie session, never the iOS bearer token.
function createWebRoutes({ db, insecureCookies, originSecret, loginQueue, now }) {
  const cookieName = insecureCookies ? 'finup' : '__Host-finup'
  const cookie = (value, maxAge) =>
    `${cookieName}=${value}; HttpOnly; ${insecureCookies ? '' : 'Secure; '}SameSite=Strict; Path=/; Max-Age=${maxAge}`
  const tokenOf = (req) =>
    (req.headers.cookie ?? '').split(';').map((pair) => pair.trim()).find((pair) => pair.startsWith(`${cookieName}=`))
      ?.slice(cookieName.length + 1) ?? ''
  const attempt = createLimiter(now)
  const expected = originSecret?.length >= MIN_ORIGIN_SECRET ? sha(originSecret) : null
  // Vercel adds the secret; without it the request did not come through the site.
  const fromSite = (req) =>
    insecureCookies || (expected !== null && timingSafeEqual(sha(req.headers['x-origin-secret'] ?? ''), expected))
  // Set by Vercel to the visitor's address, so only read after fromSite checked the secret.
  // Never X-Forwarded-For: behind Vercel it ends in Vercel's address.
  const clientIp = (req) => (!insecureCookies && req.headers['x-real-ip']) || req.socket.remoteAddress
  const noContent = (res, setCookie) => {
    res.writeHead(204, { 'Set-Cookie': setCookie, 'Cache-Control': 'no-store' })
    res.end()
  }
  // undefined when the body is not JSON; JSON.parse errors quote the body, so they are dropped.
  const parse = (body) => {
    try {
      return JSON.parse(body.toString('utf8'))
    } catch {}
  }

  // Audio is not application/json, so here only Sec-Fetch-Site stops other sites: absent is refused.
  const denyVoice = (req) => {
    if (!sessionEmail(db, tokenOf(req), now())) return [401, 'unauthorized']
    if (!fromSite(req)) return [403, 'forbidden']
    if (req.headers['sec-fetch-site'] !== 'same-origin') return [403, 'forbidden']
  }

  const routes = async (req, res) => {
    const route = `${req.method} ${req.url}`
    if (!['POST /v1/session', 'GET /v1/session', 'DELETE /v1/session', 'GET /v1/state', 'POST /v1/changes'].includes(route)) {
      return json(res, 404, { error: 'not_found' })
    }
    if (!fromSite(req)) return json(res, 403, { error: 'forbidden' })
    if (req.method !== 'GET') {
      // SameSite is not enough on shared domains such as sslip.io.
      if ((req.headers['sec-fetch-site'] ?? 'same-origin') !== 'same-origin') return json(res, 403, { error: 'forbidden' })
      if (mediaType(req) !== 'application/json') return json(res, 415, { error: 'unsupported_media_type' })
    }

    if (route === 'POST /v1/session') {
      const body = await readBody(req, MAX_LOGIN_BYTES)
      const { email, password } = (body && parse(body)) || {}
      if (typeof email !== 'string' || typeof password !== 'string') return json(res, 400, { error: 'invalid_request' })
      // Refused before counting, so a flood cannot grow the limiter without bound.
      if (loginQueue.full()) return json(res, 429, { error: 'too_many_attempts' })
      // Counted only for well-formed attempts, and before the password is checked.
      const succeeded = attempt(clientIp(req))
      if (!succeeded) return json(res, 429, { error: 'too_many_attempts' })
      const token = password.length <= MAX_PASSWORD && (await loginQueue.run(() => openSession(db, email, password, now())))
      if (!token) return json(res, 401, { error: 'invalid_credentials' })
      succeeded()
      return noContent(res, cookie(token, SESSION_SECONDS))
    }

    if (route === 'DELETE /v1/session') {
      closeSession(db, tokenOf(req))
      return noContent(res, cookie('', 0))
    }

    const email = sessionEmail(db, tokenOf(req), now())
    if (!email) return json(res, 401, { error: 'unauthorized' })
    if (route === 'GET /v1/session') return json(res, 200, { email })
    if (route === 'GET /v1/state') return json(res, 200, readState(db))

    const body = await readBody(req, MAX_JSON_BYTES)
    if (!body) return json(res, 413, { error: 'too_large' })
    try {
      return json(res, 200, applyChanges(db, parse(body)))
    } catch (error) {
      if (error instanceof InvalidChange) return json(res, 400, { error: 'invalid_change' })
      if (error instanceof TooLarge) return json(res, 413, { error: 'too_large' })
      throw error
    }
  }

  return { routes, denyVoice }
}

// ponytail: one shared bearer token for a single-user app; per-user auth when there are users.
export function createApp({
  token,
  transcribe = openrouter.transcribe,
  extractEntry = openrouter.extractEntry,
  db = openDatabase(':memory:'),
  insecureCookies = false,
  originSecret,
  loginQueue = createQueue(),
  now = Date.now,
}) {
  const expected = sha(`Bearer ${token}`)
  const web = createWebRoutes({ db, insecureCookies, originSecret, loginQueue, now })

  return createServer(async (req, res) => {
    try {
      // HEAD too: uptime monitors (UptimeRobot) probe with it; Node drops the body.
      if ((req.method === 'GET' || req.method === 'HEAD') && req.url === '/health') return json(res, 200, { ok: true })
      if (req.method !== 'POST' || req.url !== '/v1/voice-entries') return await web.routes(req, res)
      // iOS sends the Bearer token; the web app, without one, its session cookie.
      if (!timingSafeEqual(sha(req.headers.authorization ?? ''), expected)) {
        const denied = req.headers.authorization ? [401, 'unauthorized'] : web.denyVoice(req)
        if (denied) return json(res, denied[0], { error: denied[1] })
      }

      const mimeType = mediaType(req)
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
      if (req.url === '/v1/voice-entries') {
        // Name, code and status only: messages can quote what the provider or the model answered.
        console.error('voice failed', error.name, error.code ?? '', error.status ?? '')
        if (!res.headersSent) json(res, 502, { error: 'upstream_failed' })
      } else {
        // Name and code only: messages and objects could carry financial data.
        console.error(req.method, req.url.split('?')[0], error.name, error.code ?? '')
        if (!res.headersSent) json(res, 500, { error: 'internal' })
      }
    }
  })
}

if (import.meta.main) {
  for (const name of ['API_TOKEN', 'OPENROUTER_API_KEY']) {
    if (!process.env[name]) throw new Error(`${name} não configurado`)
  }
  const port = Number(process.env.PORT ?? 3000)
  const insecureCookies = process.env.INSECURE_COOKIES === '1'
  const originSecret = process.env.ORIGIN_SECRET
  if (!insecureCookies && !(originSecret?.length >= MIN_ORIGIN_SECRET)) {
    console.warn(`ORIGIN_SECRET ausente ou com menos de ${MIN_ORIGIN_SECRET} caracteres: rotas da web fechadas`)
  }
  const lock = lockDatabase(DB_PATH) // fails while a restore is swapping the file
  backupDatabase(DB_PATH) // before openDatabase, which is where migrations run
  setInterval(() => backupDatabase(DB_PATH), 24 * 3600 * 1000).unref()
  const app = createApp({ token: process.env.API_TOKEN, db: openDatabase(DB_PATH), insecureCookies, originSecret })
  app.on('close', () => lock.close()) // also keeps the connection from being collected
  app.listen(port, () => console.log(`finup-api :${port}`))
}
