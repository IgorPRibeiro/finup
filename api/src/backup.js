// Cópias do banco da Finup Web em /data/backups: ao subir a API (antes de abrir o banco)
// e a cada 24 h. Por dia e versão do schema ficam a primeira cópia (finup-AAAA-MM-DD-v1.db,
// nunca sobrescrita) e a mais recente (…-v1-ultima.db); guarda os 14 dias mais recentes.
// Restaurar troca o banco, então a API precisa estar parada: enquanto roda, ela segura uma
// trava em finup.db.lock e a restauração é recusada. Na VM, dentro de ~/finup-api:
//
//   docker compose exec api ls /data/backups     # escolha a cópia
//   docker compose stop api
//   docker compose run --rm api node src/backup.js restore finup-AAAA-MM-DD-v1.db
//   docker compose start api
//
// Antes de restaurar:
// - Volta a senha daquela data. Se ela foi trocada depois (por exemplo, por ter vazado),
//   rode create-user.js de novo logo após restaurar.
// - A cópia não guarda sessões: entre de novo na web.
// - O banco atual não é apagado: fica ao lado, como finup.db.antes-<data>. Ninguém o apaga
//   sozinho; ele tem dados e sessões, então remova à mão quando não precisar mais.
//
// A integridade da cópia é conferida antes. Sem Docker, em api/:
// node src/backup.js restore <arquivo>
import { chmodSync, closeSync, copyFileSync, existsSync, mkdirSync, openSync, readdirSync, renameSync, rmSync } from 'node:fs'
import { basename, dirname, join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { DB_PATH } from './db.js'

const KEEP_DAYS = 14
const NAME = /^finup-(\d{4}-\d{2}-\d{2})-v\d+(-ultima)?\.db$/

const backupDir = (path) => join(dirname(path), 'backups')
const version = (db) => db.prepare('PRAGMA user_version').get().user_version

/**
 * Held by the running API so a restore cannot swap the file under it. It is an OS file lock
 * on a database of its own: it ends with the process, and leaves the real database free.
 * Returns the connection that holds it; close it to release.
 */
export function lockDatabase(path = DB_PATH, waitMs = 5000) {
  mkdirSync(dirname(path), { recursive: true })
  closeSync(openSync(`${path}.lock`, 'a', 0o600))
  const lock = new DatabaseSync(`${path}.lock`)
  try {
    lock.exec(`PRAGMA busy_timeout = ${waitMs}; BEGIN EXCLUSIVE`)
    return lock
  } catch (error) {
    lock.close()
    if ((error.errcode & 0xff) !== 5) throw error // 5 = SQLITE_BUSY
    throw new Error('A API está no ar (ou há uma restauração em andamento). Pare-a com `docker compose stop api` e tente de novo.')
  }
}

// A copy must not carry logins; secure_delete also wipes the freed pages.
function dropSessions(path) {
  const db = new DatabaseSync(path)
  try {
    db.exec('PRAGMA secure_delete = ON; DELETE FROM sessions')
  } finally {
    db.close()
  }
}

/** Returns the copy's path, or null when there is no database or the copy failed. Never throws. */
export function backupDatabase(path = DB_PATH, now = new Date()) {
  let db
  try {
    if (!existsSync(path)) return null
    const dir = backupDir(path)
    mkdirSync(dir, { recursive: true, mode: 0o700 })
    chmodSync(dir, 0o700)
    db = new DatabaseSync(path)
    db.exec('PRAGMA busy_timeout = 5000')
    const schema = version(db)
    // The version in the name keeps the copy made before a migration. The first copy of the
    // day is never replaced, so a restart after something went wrong cannot overwrite it.
    const base = join(dir, `finup-${now.toISOString().slice(0, 10)}-v${schema}`)
    const target = existsSync(`${base}.db`) ? `${base}-ultima.db` : `${base}.db`
    // Written aside and renamed, so a failure never damages an earlier copy.
    rmSync(`${target}.tmp`, { force: true })
    db.prepare('VACUUM INTO ?').run(`${target}.tmp`)
    chmodSync(`${target}.tmp`, 0o600)
    if (schema > 0) dropSessions(`${target}.tmp`)
    renameSync(`${target}.tmp`, target)
    // Counted in days, so many restarts in one day push nothing out.
    const copies = readdirSync(dir).filter((name) => NAME.test(name))
    const days = [...new Set(copies.map((name) => name.match(NAME)[1]))].sort()
    const kept = new Set(days.slice(-KEEP_DAYS))
    for (const name of copies) if (!kept.has(name.match(NAME)[1])) rmSync(join(dir, name))
    return target
  } catch (error) {
    // Codes only: nothing from the database reaches the log.
    console.error('backup failed', error.name, error.code ?? '', error.errcode ?? '')
    return null
  } finally {
    db?.close()
  }
}

/** Replaces the database with a copy from the backup folder; returns where the old one went. */
export function restoreDatabase(name, path = DB_PATH, now = new Date()) {
  if (!NAME.test(name ?? '') || basename(name) !== name) throw new Error('Nome de backup inválido.')
  const lock = lockDatabase(path, 0)
  try {
    return replaceDatabase(join(backupDir(path), name), path, now)
  } finally {
    lock.close()
  }
}

function replaceDatabase(source, path, now) {
  const db = new DatabaseSync(source, { readOnly: true })
  try {
    const ok = db.prepare('PRAGMA integrity_check').get().integrity_check === 'ok'
    if (!ok || version(db) === 0 || db.prepare('PRAGMA foreign_key_check').all().length) {
      throw new Error('O backup não passou na conferência de integridade.')
    }
  } finally {
    db.close()
  }

  copyFileSync(source, `${path}.tmp`)
  chmodSync(`${path}.tmp`, 0o600)
  const kept = `${path}.antes-${now.toISOString().replace(/[:.]/g, '-')}`
  // The journal goes with its database: left behind, SQLite would replay it onto the restored one.
  for (const suffix of ['-journal', '']) {
    if (!existsSync(path + suffix)) continue
    renameSync(path + suffix, kept + suffix)
    chmodSync(kept + suffix, 0o600)
  }
  renameSync(`${path}.tmp`, path)
  return kept
}

if (import.meta.main) {
  const [command, name] = process.argv.slice(2)
  if (command !== 'restore') {
    console.error('Uso: node src/backup.js restore <arquivo de backups/>')
    process.exit(1)
  }
  try {
    console.log(`Restaurado. O banco anterior ficou em ${restoreDatabase(name)}`)
  } catch (error) {
    console.error(error.message)
    process.exit(1)
  }
}
