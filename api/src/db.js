// Web app data (one account). Column names are the contract's field names, so
// each TABLES entry drives validation, writing and reading.
import { DatabaseSync } from 'node:sqlite'
import { chmodSync, closeSync, existsSync, mkdirSync, openSync } from 'node:fs'
import { dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

export const DB_PATH = process.env.DB_PATH || fileURLToPath(new URL('../data/finup.db', import.meta.url))
export const MAX_TRANSACTIONS = 5000

export class InvalidChange extends Error {}
export class TooLarge extends Error {}

const text = (max) => (v) => typeof v === 'string' && v.length > 0 && v.length <= max && !v.includes('\0') && v.isWellFormed()
const match = (regex) => (v) => typeof v === 'string' && regex.test(v)
const oneOf = (...values) => (v) => values.includes(v)
const bool = (v) => typeof v === 'boolean'
const cents = Number.isSafeInteger
const limit = (v) => Number.isSafeInteger(v) && v >= 0
const id = match(/^[A-Za-z0-9-]{1,64}$/)
const color = match(/^#[0-9A-Fa-f]{6}$/)
// Round trip rejects days that do not exist, such as 2026-02-30.
const day = (v) => match(/^\d{4}-\d{2}-\d{2}$/)(v) && new Date(`${v}T00:00:00Z`).toJSON()?.startsWith(v) === true

const TABLES = {
  banks: {
    id, name: text(100), type: oneOf('Conta corrente', 'Conta digital', 'Poupança', 'Cartão de crédito', 'Dinheiro'),
    color, initialCents: cents, main: bool,
  },
  categories: { id, name: text(100), icon: text(40), color, kind: oneOf('gasto', 'receita', 'ambos') },
  transactions: {
    id, date: day, name: text(200), categoryId: id, bankId: id, cents, source: oneOf('Manual', 'Importado'),
    isTransfer: bool, transferSetByUser: bool, dedupeKey: (v) => v === null || text(200)(v),
  },
  shopping: { id, name: text(100), quantity: (v) => v === '' || text(20)(v), done: bool },
}
const SETTINGS = { dailyLimitCents: limit, monthBudgetCents: limit }
const BOOLEANS = ['main', 'isTransfer', 'transferSetByUser', 'done']

const DEFAULT_CATEGORIES = [
  ['alim', 'Alimentação', 'cart', '#FF9F0A', 'gasto'], ['transp', 'Transporte', 'car', '#64D2FF', 'gasto'],
  ['moradia', 'Moradia', 'home', '#7D7AFF', 'gasto'], ['contas', 'Contas', 'bolt', '#FFD60A', 'gasto'],
  ['saude', 'Saúde', 'heart', '#FF6482', 'gasto'], ['lazer', 'Lazer', 'film', '#BF5AF2', 'gasto'],
  ['compras', 'Compras', 'bag', '#D4A373', 'gasto'], ['salario', 'Salário', 'briefcase', '#30D158', 'receita'],
  ['freela', 'Freelance', 'laptop', '#63E6E2', 'receita'], ['invest', 'Investimentos', 'trend', '#0A84FF', 'receita'],
  ['outros', 'Outros', 'dots', '#AEAEB2', 'ambos'],
]

const SCHEMA = `
  CREATE TABLE banks (id TEXT PRIMARY KEY, name TEXT NOT NULL, type TEXT NOT NULL, color TEXT NOT NULL,
    initialCents INTEGER NOT NULL, main INTEGER NOT NULL);
  CREATE TABLE categories (id TEXT PRIMARY KEY, name TEXT NOT NULL, icon TEXT NOT NULL, color TEXT NOT NULL, kind TEXT NOT NULL);
  CREATE TABLE transactions (id TEXT PRIMARY KEY, date TEXT NOT NULL, name TEXT NOT NULL,
    categoryId TEXT NOT NULL REFERENCES categories DEFERRABLE INITIALLY DEFERRED,
    bankId TEXT NOT NULL REFERENCES banks DEFERRABLE INITIALLY DEFERRED,
    cents INTEGER NOT NULL, source TEXT NOT NULL, isTransfer INTEGER NOT NULL, transferSetByUser INTEGER NOT NULL,
    dedupeKey TEXT UNIQUE);
  CREATE INDEX transactionsCategory ON transactions (categoryId);
  CREATE INDEX transactionsBank ON transactions (bankId);
  CREATE TABLE settings (id INTEGER PRIMARY KEY CHECK (id = 1), dailyLimitCents INTEGER NOT NULL, monthBudgetCents INTEGER NOT NULL);
  INSERT INTO settings VALUES (1, 0, 0);
  CREATE TABLE account (id INTEGER PRIMARY KEY CHECK (id = 1), email TEXT NOT NULL, passwordHash TEXT NOT NULL);
  CREATE TABLE sessions (tokenHash TEXT PRIMARY KEY, expiresAt INTEGER NOT NULL);
`

// The index is the user_version a migration starts from. Never edit one that has shipped.
const MIGRATIONS = [
  (db) => {
    db.exec(SCHEMA)
    const insert = db.prepare('INSERT INTO categories VALUES (?, ?, ?, ?, ?)')
    for (const category of DEFAULT_CATEGORIES) insert.run(...category)
  },
  (db) => db.exec('CREATE TABLE shopping (id TEXT PRIMARY KEY, name TEXT NOT NULL, quantity TEXT NOT NULL, done INTEGER NOT NULL)'),
]

export function transaction(db, work) {
  db.exec('BEGIN IMMEDIATE')
  try {
    const result = work()
    db.exec('COMMIT') // deferred foreign keys are checked here
    return result
  } catch (error) {
    if (db.isTransaction) db.exec('ROLLBACK')
    throw error
  }
}

// Readable by the owner only, also for files a volume already has. SQLite creates its
// journal and WAL with the database's mode.
function ownerOnly(path) {
  mkdirSync(dirname(path), { recursive: true })
  closeSync(openSync(path, 'a', 0o600))
  for (const suffix of ['', '-journal', '-wal', '-shm']) if (existsSync(path + suffix)) chmodSync(path + suffix, 0o600)
}

export function openDatabase(path) {
  if (path !== ':memory:') ownerOnly(path)
  const db = new DatabaseSync(path)
  // busy_timeout: create-user.js writes to the same file while the server runs.
  db.exec('PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000')
  transaction(db, () => {
    const { user_version: version } = db.prepare('PRAGMA user_version').get()
    // A newer database (code rolled back) is left as it is.
    if (version >= MIGRATIONS.length) return
    for (const migrate of MIGRATIONS.slice(version)) migrate(db)
    db.exec(`PRAGMA user_version = ${MIGRATIONS.length}`)
  })
  return db
}

export function readState(db) {
  const rows = (table) =>
    db.prepare(`SELECT ${Object.keys(TABLES[table]).join(', ')} FROM ${table} ORDER BY rowid`).all().map((plain) => {
      const row = { ...plain } // node:sqlite rows have no prototype
      for (const key of BOOLEANS) if (key in row) row[key] = row[key] === 1
      return row
    })
  return {
    banks: rows('banks'),
    categories: rows('categories'),
    transactions: rows('transactions'),
    shopping: rows('shopping'),
    settings: { ...db.prepare(`SELECT ${Object.keys(SETTINGS).join(', ')} FROM settings`).get() },
  }
}

const check = (ok) => {
  if (!ok) throw new InvalidChange()
}
const isObject = (v) => typeof v === 'object' && v !== null && !Array.isArray(v)
const onlyKeys = (v, keys) => check(isObject(v) && Object.keys(v).every((key) => keys.includes(key)))
const record = (v, fields) => {
  onlyKeys(v, Object.keys(fields))
  for (const [key, valid] of Object.entries(fields)) check(Object.hasOwn(v, key) && valid(v[key]))
}

function validate(changes) {
  onlyKeys(changes, ['put', 'delete', 'settings'])
  const { put = {}, delete: remove = {}, settings } = changes
  for (const group of [put, remove]) {
    onlyKeys(group, Object.keys(TABLES))
    for (const list of Object.values(group)) check(Array.isArray(list))
  }
  if ((put.transactions?.length ?? 0) + (remove.transactions?.length ?? 0) > MAX_TRANSACTIONS) throw new TooLarge()
  for (const [table, list] of Object.entries(put)) for (const item of list) record(item, TABLES[table])
  for (const list of Object.values(remove)) for (const item of list) check(id(item))
  if (settings !== undefined) record(settings, SETTINGS)
  return { put, remove, settings }
}

/** Applies the whole change or nothing. Deletes run before puts. */
export function applyChanges(db, changes) {
  const { put, remove, settings } = validate(changes)
  try {
    return transaction(db, () => {
      for (const [table, ids] of Object.entries(remove)) {
        const statement = db.prepare(`DELETE FROM ${table} WHERE id = ?`)
        for (const item of ids) statement.run(item)
      }

      const skipped = []
      const exists = db.prepare('SELECT 1 FROM transactions WHERE id = ?')
      const keyTaken = db.prepare('SELECT 1 FROM transactions WHERE dedupeKey = ?')
      for (const [table, fields] of Object.entries(TABLES)) {
        const columns = Object.keys(fields)
        // Upsert, not REPLACE: REPLACE would silently delete the row holding the same dedupeKey.
        const upsert = db.prepare(
          `INSERT INTO ${table} (${columns.join(', ')}) VALUES (${columns.map(() => '?').join(', ')})
           ON CONFLICT (id) DO UPDATE SET ${columns.map((c) => `${c} = excluded.${c}`).join(', ')}`,
        )
        for (const item of put[table] ?? []) {
          if (table === 'transactions' && item.dedupeKey !== null && !exists.get(item.id) && keyTaken.get(item.dedupeKey)) {
            skipped.push(item.id)
            continue
          }
          upsert.run(...columns.map((c) => (typeof item[c] === 'boolean' ? Number(item[c]) : item[c])))
        }
      }

      if (settings) {
        db.prepare('UPDATE settings SET dailyLimitCents = ?, monthBudgetCents = ?')
          .run(settings.dailyLimitCents, settings.monthBudgetCents)
      }

      const banks = db.prepare('SELECT count(*) AS total, coalesce(sum(main), 0) AS main FROM banks').get()
      check(banks.total === 0 || banks.main === 1)
      check(db.prepare("SELECT 1 FROM categories WHERE id = 'outros'").get())
      return { skipped }
    })
  } catch (error) {
    // 19 = SQLITE_CONSTRAINT: dangling bank/category, or a dedupeKey owned by another row.
    if ((error.errcode & 0xff) === 19) throw new InvalidChange()
    throw error
  }
}
