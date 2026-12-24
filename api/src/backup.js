// Cópias do banco da Finup Web em /data/backups: ao subir a API (antes de abrir o banco)
// e a cada 24 h, uma por dia e por versão do schema, guardando as 14 mais recentes.
// Restaurar troca o banco, então a API precisa estar parada. Na VM, dentro de ~/finup-api:
//
//   docker compose exec api ls /data/backups     # escolha a cópia
//   docker compose stop api
//   docker compose run --rm api node src/backup.js restore finup-AAAA-MM-DD-v1.db
//   docker compose start api
//
// A cópia tem a integridade conferida antes, e o banco atual não é apagado: fica ao lado,
// como finup.db.antes-<data>. A cópia não guarda sessões: depois de restaurar, entre de novo
// na web. Sem Docker, em api/: node src/backup.js restore <arquivo>
import { chmodSync, copyFileSync, existsSync, mkdirSync, readdirSync, renameSync, rmSync } from 'node:fs'
import { basename, dirname, join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { DB_PATH } from './db.js'

const KEEP = 14
const NAME = /^finup-\d{4}-\d{2}-\d{2}-v\d+\.db$/

const backupDir = (path) => join(dirname(path), 'backups')
const version = (db) => db.prepare('PRAGMA user_version').get().user_version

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
    // The version in the name keeps the copy made before a migration.
    const target = join(dir, `finup-${now.toISOString().slice(0, 10)}-v${schema}.db`)
    // Written aside and renamed, so a failure never damages an earlier copy.
    rmSync(`${target}.tmp`, { force: true })
    db.prepare('VACUUM INTO ?').run(`${target}.tmp`)
    chmodSync(`${target}.tmp`, 0o600)
    if (schema > 0) dropSessions(`${target}.tmp`)
    renameSync(`${target}.tmp`, target)
    for (const old of readdirSync(dir).filter((name) => NAME.test(name)).sort().slice(0, -KEEP)) rmSync(join(dir, old))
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
  const source = join(backupDir(path), name)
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
