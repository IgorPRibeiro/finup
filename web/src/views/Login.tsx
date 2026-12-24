import { useState, type FormEvent, type PointerEvent } from 'react'
import { Icon } from '../components/Icon.tsx'
import { ApiError } from '../lib/api.ts'
import { store } from '../store.ts'
import './login.css'

// Fundo de cubos do design: altura e ritmo pseudoaleatórios, sorteados uma vez.
const random = (n: number) => {
  const x = Math.sin(n * 12.9898 + 78.233) * 43758.5453
  return x - Math.floor(x)
}
const CUBES = Array.from({ length: 48 * 48 }, (_, i) => {
  const duration = 6 + random(i + 5000) * 5
  const style = { '--h': `${10 + Math.round(random(i) * 30)}px`, '--d': `${duration.toFixed(2)}s`, animationDelay: `${(-random(i + 9000) * duration).toFixed(2)}s` }
  return <span key={i} className="cube" style={style} />
})

function track(event: PointerEvent<HTMLDivElement>) {
  if (event.pointerType === 'touch') return
  const box = event.currentTarget.getBoundingClientRect()
  event.currentTarget.style.setProperty('--mx', `${event.clientX - box.left}px`)
  event.currentTarget.style.setProperty('--my', `${event.clientY - box.top}px`)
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
        <div className="login-glow" />
        <div className="cubes-wrap"><div className="cubes">{CUBES}</div></div>
        <div className="login-tint" />
        <div className="cube-spot" />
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
