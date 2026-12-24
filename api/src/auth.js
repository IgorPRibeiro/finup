// The web app's single account: password, sessions and login rate limit.
import { createHash, randomBytes, scrypt, timingSafeEqual } from 'node:crypto'
import { promisify } from 'node:util'

export const SESSION_SECONDS = 30 * 24 * 3600
export const MIN_PASSWORD = 12
export const MAX_PASSWORD = 200

const WINDOW_MS = 15 * 60 * 1000
const PER_IP = 5
const GLOBAL = 50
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
  db.prepare('INSERT OR REPLACE INTO account (id, email, passwordHash) VALUES (1, ?, ?)').run(email.trim().toLowerCase(), passwordHash)
  db.exec('DELETE FROM sessions')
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
  db.prepare('INSERT INTO sessions (tokenHash, expiresAt) VALUES (?, ?)').run(sha(token), now + SESSION_SECONDS * 1000)
  return token
}

export const sessionEmail = (db, token, now) =>
  db.prepare('SELECT email FROM sessions, account WHERE tokenHash = ? AND expiresAt > ?').get(sha(token), now)?.email

export const closeSession = (db, token) => db.prepare('DELETE FROM sessions WHERE tokenHash = ?').run(sha(token))

/**
 * Counts an attempt before the password is checked, so parallel guesses cannot
 * slip through. Returns null when blocked, else a function to call on success.
 * ponytail: in memory with one shared fixed window; a restart clears it.
 */
export function createLimiter(now) {
  const byIp = new Map()
  let total = 0
  let resetAt = 0
  return (ip) => {
    if (now() >= resetAt) {
      byIp.clear()
      total = 0
      resetAt = now() + WINDOW_MS
    }
    const count = byIp.get(ip) ?? 0
    if (total >= GLOBAL || count >= PER_IP) return null
    byIp.set(ip, count + 1)
    total++
    return () => {
      byIp.delete(ip)
      total--
    }
  }
}
