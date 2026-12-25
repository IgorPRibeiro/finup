import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { chmodSync, existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { backupDatabase, restoreDatabase } from '../src/backup.js'
import { applyChanges, openDatabase, readState } from '../src/db.js'

const bank = { id: 'b1', name: 'Banco Demo', type: 'Conta corrente', color: '#0A84FF', initialCents: 1234, main: true }
const day = (n) => new Date(Date.UTC(2026, 0, n, 12))
const mode = (path) => statSync(path).mode & 0o777

function withDir(fn) {
  const dir = mkdtempSync(join(tmpdir(), 'finup-'))
  try {
    fn({ dir, path: join(dir, 'finup.db'), backups: join(dir, 'backups') })
  } finally {
    rmSync(dir, { recursive: true })
  }
}
const write = (path, changes) => {
  const db = openDatabase(path)
  applyChanges(db, changes)
  db.close()
}
const banks = (path) => {
  const db = openDatabase(path)
  const state = readState(db).banks
  db.close()
  return state
}

test('grava, copia, estraga, restaura e confere', () => {
  withDir(({ dir, path, backups }) => {
    write(path, { put: { banks: [bank] } })
    const copy = backupDatabase(path, day(1))
    assert.equal(copy, join(backups, 'finup-2026-01-01-v1.db'))
    assert.equal(mode(backups), 0o700)
    assert.equal(mode(copy), 0o600)

    writeFileSync(path, 'estragado')
    writeFileSync(`${path}-journal`, 'sobra')
    const kept = restoreDatabase('finup-2026-01-01-v1.db', path, day(2))
    assert.deepEqual(banks(path), [bank])
    assert.equal(mode(path), 0o600)
    // The replaced database is kept, and its journal does not stay next to the restored one.
    assert.equal(readFileSync(kept, 'utf8'), 'estragado')
    assert.equal(readFileSync(`${kept}-journal`, 'utf8'), 'sobra')
    assert.ok(!existsSync(`${path}-journal`))
    assert.ok(existsSync(copy), 'o backup continua lá')
    assert.ok(!readdirSync(dir).some((name) => name.endsWith('.tmp')))
  })
})

test('a cópia sai sem sessões; o banco em uso continua com elas', () => {
  withDir(({ path }) => {
    write(path, {})
    const db = openDatabase(path)
    db.prepare('INSERT INTO sessions VALUES (?, ?)').run('hash-de-sessao-sintetico', Date.now() + 1000)
    const copy = backupDatabase(path, day(1))
    assert.equal(db.prepare('SELECT count(*) AS n FROM sessions').get().n, 1)
    db.close()
    // Not even in free pages.
    assert.ok(!readFileSync(copy).includes('hash-de-sessao-sintetico'))
  })
})

test('guarda os 14 mais recentes; no mesmo dia fica a cópia mais nova', () => {
  withDir(({ path, backups }) => {
    write(path, {})
    for (let n = 1; n <= 16; n++) backupDatabase(path, day(n))
    write(path, { put: { banks: [bank] } })
    backupDatabase(path, day(16))
    const names = readdirSync(backups).sort()
    assert.equal(names.length, 14)
    assert.equal(names[0], 'finup-2026-01-03-v1.db')
    write(path, { delete: { banks: ['b1'] } })
    restoreDatabase('finup-2026-01-16-v1.db', path, day(17))
    assert.deepEqual(banks(path), [bank])
  })
})

test('a cópia anterior a uma migração não é sobrescrita pela posterior', () => {
  withDir(({ path, backups }) => {
    write(path, {})
    backupDatabase(path, day(1))
    const db = openDatabase(path)
    db.exec('PRAGMA user_version = 2')
    db.close()
    backupDatabase(path, day(1))
    assert.deepEqual(readdirSync(backups).sort(), ['finup-2026-01-01-v1.db', 'finup-2026-01-01-v2.db'])
  })
})

test('sem banco não há o que copiar; falha é registrada sem derrubar', (t) => {
  withDir(({ path, backups }) => {
    assert.equal(backupDatabase(path), null)
    assert.ok(!existsSync(path) && !existsSync(backups))
    const logged = t.mock.method(console, 'error', () => {})
    writeFileSync(path, 'não é um banco')
    assert.equal(backupDatabase(path), null)
    assert.equal(logged.mock.callCount(), 1)
  })
})

test('restauração recusa arquivo ruim ou fora da pasta e não toca no banco atual', () => {
  withDir(({ path, backups }) => {
    write(path, { put: { banks: [bank] } })
    const copy = backupDatabase(path, day(1))
    const bytes = readFileSync(copy)
    chmodSync(copy, 0o600)
    writeFileSync(copy, bytes.subarray(0, bytes.length / 2))
    for (const name of ['finup-2026-01-01-v1.db', 'nao-existe.db', '../finup.db', undefined]) {
      assert.throws(() => restoreDatabase(name, path), String(name))
    }
    assert.deepEqual(banks(path), [bank])
  })
})

test('comando de restauração', () => {
  withDir(({ path }) => {
    write(path, { put: { banks: [bank] } })
    backupDatabase(path, day(1))
    write(path, { delete: { banks: ['b1'] } })
    const run = (...args) => spawnSync(process.execPath, ['src/backup.js', ...args], {
      encoding: 'utf8', cwd: new URL('..', import.meta.url), env: { ...process.env, DB_PATH: path },
    })
    assert.notEqual(run().status, 0)
    assert.notEqual(run('restore', 'nao-existe.db').status, 0)
    const ok = run('restore', 'finup-2026-01-01-v1.db')
    assert.equal(ok.status, 0, ok.stderr)
    assert.deepEqual(banks(path), [bank])
  })
})
