// The web app's single account: password, sessions and login rate limit.
import { createHash, randomBytes, scrypt, timingSafeEqual } from 'node:crypto'
import { isIPv6 } from 'node:net'
import { transaction } from './db.js'
import { promisify } from 'node:util'

export const SESSION_SECONDS = 30 * 24 * 3600
export const MIN_PASSWORD = 12
export const MAX_PASSWORD = 200

const WINDOW_MS = 15 * 60 * 1000
const PER_VISITOR = 5
// 32 MiB per hash (OWASP's N=2^15, r=8, p=3), within the container's 256 MiB.
const SCRYPT = { N: 2 ** 15, r: 8, p: 3, maxmem: 64 * 1024 * 1024 }
const derive = promisify(scrypt)
const sha = (value) => createHash('sha256').update(value).digest('hex')

async function hashPassword(password, salt = randomBytes(16)) {
  const hash = await derive(password.normalize('NFC'), salt, 32, SCRYPT)
  return `${salt.toString('hex')}:${hash.toString('hex')}`
}

/** Creates or replaces the account; every open session ends. */
export async function createAccount(db, email, password) {
  const passwordHash = await hashPassword(password)
  transaction(db, () => {
    db.prepare('INSERT OR REPLACE INTO account (id, email, passwordHash) VALUES (1, ?, ?)').run(email.trim().toLowerCase(), passwordHash)
    db.exec('DELETE FROM sessions')
  })
}

/** The new session token, or null when the credentials are wrong. */
export async function openSession(db, email, password, now) {
  const account = db.prepare('SELECT email, passwordHash FROM account').get()
  // Hash even without a matching account, so timing does not reveal the e-mail.
  const [salt, expected] = (account?.passwordHash ?? `${'0'.repeat(32)}:${'0'.repeat(64)}`).split(':')
  const [, actual] = (await hashPassword(password, Buffer.from(salt, 'hex'))).split(':')
  const matches = timingSafeEqual(Buffer.from(actual), Buffer.from(expected))
  if (!matches || account?.email !== email.trim().toLowerCase()) return null

  const token = randomBytes(32).toString('base64url')
  db.prepare('DELETE FROM sessions WHERE expiresAt <= ?').run(now)
  // Only if the password checked above is still the current one: it may have changed meanwhile.
  const { changes } = db.prepare('INSERT INTO sessions SELECT ?, ? FROM account WHERE passwordHash = ?')
    .run(sha(token), now + SESSION_SECONDS * 1000, account.passwordHash)
  return changes ? token : null
}

export const sessionEmail = (db, token, now) =>
  db.prepare('SELECT email FROM sessions, account WHERE tokenHash = ? AND expiresAt > ?').get(sha(token), now)?.email

export const closeSession = (db, token) => db.prepare('DELETE FROM sessions WHERE tokenHash = ?').run(sha(token))

// An IPv6 visitor usually holds a whole /64, so that is what gets counted.
function visitorKey(ip) {
  if (!isIPv6(ip) || ip.includes('.')) return ip // IPv4, also when mapped into IPv6
  const [head, tail = []] = ip.split('%')[0].split('::').map((part) => (part ? part.split(':') : []))
  const groups = [...head, ...Array(8 - head.length - tail.length).fill('0'), ...tail]
  return groups.slice(0, 4).map((group) => parseInt(group, 16).toString(16)).join(':')
}

/**
 * Counts an attempt before the password is checked, so parallel guesses cannot
 * slip through. Returns null when blocked, else a function to call on success.
 * No cap across visitors: it would let strangers lock the owner out.
 * ponytail: in memory with one shared fixed window; a restart clears it.
 */
export function createLimiter(now) {
  const attempts = new Map()
  let resetAt = 0
  return (ip) => {
    if (now() >= resetAt) {
      attempts.clear()
      resetAt = now() + WINDOW_MS
    }
    const key = visitorKey(ip)
    const count = attempts.get(key) ?? 0
    if (count >= PER_VISITOR) return null
    attempts.set(key, count + 1)
    return () => attempts.delete(key)
  }
}

/** Bounds the CPU and memory of password checks: each scrypt takes 32 MiB. */
export function createQueue(running = 2, waiting = 20) {
  let active = 0
  const queue = []
  return {
    full: () => active >= running && queue.length >= waiting,
    async run(work) {
      if (active < running) active++
      else await new Promise((resolve) => queue.push(resolve)) // inherits the finished job's slot
      try {
        return await work()
      } finally {
        if (queue.length) queue.shift()()
        else active--
      }
    },
  }
}
