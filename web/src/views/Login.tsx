import { useState, type FormEvent, type PointerEvent } from 'react'
import { Icon } from '../components/Icon.tsx'
import { ApiError } from '../lib/api.ts'
import { store } from '../store.ts'
import './login.css'

// Fundo em relevo: cubos isométricos parados, num pattern que se repete sem emenda.
// Fica no <svg> da página porque a CSP do site bloqueia data: no CSS.
const random = (n: number) => {
  const x = Math.sin(n * 12.9898 + 78.233) * 43758.5453
  return x - Math.floor(x)
}
const [COLUMNS, ROWS] = [10, 36] // ROWS par, para o zigue-zague fechar na repetição
const [TILE_WIDTH, TILE_HEIGHT] = [COLUMNS * 68, ROWS * 18]
// De trás para a frente; as linhas e colunas além das bordas completam o ladrilho vizinho.
const CUBES = Array.from({ length: (ROWS + 7) * (COLUMNS + 2) }, (_, i) => {
  const row = Math.floor(i / (COLUMNS + 2)) - 4
  const column = (i % (COLUMNS + 2)) - 1
  const height = random(((row + ROWS) % ROWS) * COLUMNS + ((column + COLUMNS) % COLUMNS))
  const x = column * 68 + (row & 1 ? 34 : 0)
  const y = Math.round(row * 18 - height * 34)
  const light = Math.round(height * 5) // quanto mais alto, um pouco mais claro
  return (
    <g key={i}>
      <path fill="#030406" d={`M${x - 29} ${y}l29 15v55l-29-15z`} />
      <path fill="#06070a" d={`M${x + 29} ${y}l-29 15v55l29-15z`} />
      <path fill={`rgb(${8 + light} ${10 + light} ${14 + light})`} stroke="#a9d1ff" strokeOpacity={0.06 + height * 0.09} d={`M${x - 29} ${y}l29-15 29 15-29 15z`} />
    </g>
  )
})
const RELIEF = (
  <svg className="login-relief" width="100%" height="100%">
    <pattern id="relevo" width={TILE_WIDTH} height={TILE_HEIGHT} patternUnits="userSpaceOnUse">{CUBES}</pattern>
    <rect width="100%" height="100%" fill="url(#relevo)" />
  </svg>
)

// A luz do cursor anda por transform: mover não repinta o fundo.
function track(event: PointerEvent<HTMLDivElement>) {
  if (event.pointerType === 'touch') return
  const box = event.currentTarget.getBoundingClientRect()
  const spot = event.currentTarget.querySelector<HTMLElement>('.login-spot')!
  spot.style.transform = `translate(${event.clientX - box.left}px, ${event.clientY - box.top}px)`
}

function message(error: unknown) {
  if (error instanceof ApiError && error.status === 401) return 'E-mail ou senha incorretos.'
  if (error instanceof ApiError && error.status === 429) return 'Muitas tentativas. Aguarde alguns minutos e tente de novo.'
  return 'Não foi possível falar com o servidor. Tente de novo.'
}

export function Login() {
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const [show, setShow] = useState(false)

  // Campos sem estado do React: o gerenciador de senhas preenche direto e o erro não limpa nada.
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = new FormData(event.currentTarget)
    const email = String(form.get('email')).trim()
    const password = String(form.get('password'))
    if (!/^\S+@\S+\.\S+$/.test(email)) return setError('Digite um e-mail válido.')
    if (!password) return setError('Digite sua senha.')
    setError('')
    setBusy(true)
    try {
      // Entrar sempre leva ao Início, mesmo que a sessão tenha vencido em outra tela.
      window.location.hash = ''
      await store.signIn(email, password)
    } catch (failure) {
      setError(message(failure))
      setBusy(false)
    }
  }

  return (
    <div className="login" onPointerMove={track}>
      <div className="login-background" aria-hidden="true">
        {RELIEF}
        <div className="login-glow" />
        <div className="login-tint" />
        <div className="login-spot" />
      </div>
      <main>
        <div className="login-intro">
          <div className="brand">
            <span className="brand-mark" aria-hidden="true">F</span>
            <span>Finup</span>
          </div>
          <h1>Seu dinheiro,<br />num lugar só.</h1>
          <p>Entre para ver o seu saldo, o limite diário e todos os lançamentos dos seus bancos.</p>
        </div>
        <section className="glass login-card" aria-labelledby="login-title">
          <form onSubmit={submit} onChange={() => setError('')} noValidate>
            <div className="login-heading">
              <h2 id="login-title">Entrar</h2>
              <span>Use o e-mail da sua conta Finup.</span>
            </div>
            <div className="login-field">
              <label htmlFor="email">E-mail</label>
              <input className="field" id="email" name="email" type="email" autoComplete="username" placeholder="voce@email.com" />
            </div>
            <div className="login-field">
              <label htmlFor="password">Senha</label>
              <div className="password">
                <input className="field" id="password" name="password" type={show ? 'text' : 'password'} autoComplete="current-password" placeholder="Sua senha" />
                <button type="button" aria-label="Mostrar senha" aria-pressed={show} onClick={() => setShow(!show)}>
                  <Icon d={`M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12zM12 9a3 3 0 1 0 0 6 3 3 0 1 0 0-6${show ? 'M3 3l18 18' : ''}`} />
                </button>
              </div>
            </div>
            {error && <div className="login-error" role="alert">{error}</div>}
            <button type="submit" className="primary" disabled={busy}>{busy ? 'Entrando…' : 'Entrar'}</button>
          </form>
        </section>
      </main>
    </div>
  )
}
