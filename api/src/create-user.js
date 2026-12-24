// Cria a conta da Finup Web ou troca a senha (encerra as sessões abertas).
// A senha (12 a 200 caracteres) é lida da entrada padrão, nunca de argumento.
// Na VM, dentro de ~/finup-api, com a API no ar:
//
//   read -rs SENHA    # digite a senha e tecle Enter; ela não aparece
//   printf '%s' "$SENHA" | docker compose exec -T api node src/create-user.js voce@exemplo.com
//   unset SENHA
//
// Sem Docker, em api/: printf '%s' "$SENHA" | node src/create-user.js voce@exemplo.com
import { text } from 'node:stream/consumers'
import { createAccount, MAX_PASSWORD, MIN_PASSWORD } from './auth.js'
import { DB_PATH, openDatabase } from './db.js'

function fail(message) {
  console.error(message)
  process.exit(1)
}

const email = process.argv[2]
if (!/^[^\s@]+@[^\s@]+$/.test(email ?? '') || email.length > 200) fail('Uso: node src/create-user.js <e-mail>  (senha na entrada padrão)')
if (process.stdin.isTTY) fail('Envie a senha pela entrada padrão (veja o topo de src/create-user.js).')

const password = (await text(process.stdin)).replace(/\r?\n$/, '')
if (password.length < MIN_PASSWORD || password.length > MAX_PASSWORD) {
  fail(`A senha precisa ter de ${MIN_PASSWORD} a ${MAX_PASSWORD} caracteres.`)
}

await createAccount(openDatabase(DB_PATH), email, password)
console.log('Conta salva.')
