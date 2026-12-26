import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { chmodSync, existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { backupDatabase, lockDatabase, restoreDatabase } from '../src/backup.js'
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

test('guarda 14 dias; reinícios não trocam a primeira cópia do dia nem expulsam dias anteriores', () => {
  withDir(({ path, backups }) => {
    write(path, {})
    for (let n = 1; n <= 16; n++) backupDatabase(path, day(n))
    write(path, { put: { banks: [bank] } })
    for (let restart = 0; restart < 20; restart++) backupDatabase(path, day(16))
    const names = readdirSync(backups).sort()
    assert.equal(names.length, 15) // 14 days, the last one with its latest copy too
    assert.equal(names[0], 'finup-2026-01-03-v1.db')
    assert.deepEqual(names.slice(-2), ['finup-2026-01-16-v1-ultima.db', 'finup-2026-01-16-v1.db'])
    backupDatabase(path, day(17))
    assert.equal(readdirSync(backups).sort()[0], 'finup-2026-01-04-v1.db')

    restoreDatabase('finup-2026-01-16-v1.db', path, day(18))
    assert.deepEqual(banks(path), [])
    restoreDatabase('finup-2026-01-16-v1-ultima.db', path, day(19))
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

test('com a trava ocupada a restauração é recusada e o banco não muda', () => {
  withDir(({ dir, path }) => {
    write(path, { put: { banks: [bank] } })
    backupDatabase(path, day(1))
    write(path, { delete: { banks: ['b1'] } })
    const lock = lockDatabase(path)
    assert.equal(mode(`${path}.lock`), 0o600)
    assert.throws(() => restoreDatabase('finup-2026-01-01-v1.db', path), /API está no ar/)
    assert.deepEqual(banks(path), [])
    assert.ok(!readdirSync(dir).some((name) => name.includes('.antes-') || name.endsWith('.tmp')))
    lock.close()
    restoreDatabase('finup-2026-01-01-v1.db', path)
    assert.deepEqual(banks(path), [bank])
  })
})

test('API no ar segura a trava; create-user roda; depois de uma queda ela sobe de novo', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'finup-'))
  const path = join(dir, 'finup.db')
  const options = {
    cwd: new URL('..', import.meta.url),
    env: { ...process.env, DB_PATH: path, PORT: '0', API_TOKEN: 'sintetico', OPENROUTER_API_KEY: 'sintetico', INSECURE_COOKIES: '1' },
  }
  const run = (args, input) => spawnSync(process.execPath, args, { ...options, encoding: 'utf8', input })
  const start = async () => {
    const child = spawn(process.execPath, ['src/server.js'], options)
    await new Promise((resolve, reject) => {
      child.stdout.once('data', resolve)
      child.once('exit', (code) => reject(new Error(`a API não subiu (${code})`)))
    })
    return child
  }
  const kill = (child) => new Promise((resolve) => child.once('exit', resolve).kill('SIGKILL'))
  let server
  try {
    server = await start()
    const account = run(['src/create-user.js', 'teste@exemplo.com'], 'senha-sintetica-123')
    assert.equal(account.status, 0, account.stderr)
    backupDatabase(path, day(1))
    const refused = run(['src/backup.js', 'restore', 'finup-2026-01-01-v1.db'])
    assert.equal(refused.status, 1)
    assert.match(refused.stderr, /API está no ar/)

    await kill(server)
    server = await start()
    await kill(server)
    const restored = run(['src/backup.js', 'restore', 'finup-2026-01-01-v1.db'])
    assert.equal(restored.status, 0, restored.stderr)
  } finally {
    server?.kill('SIGKILL')
    rmSync(dir, { recursive: true })
  }
})
