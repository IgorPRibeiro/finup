import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './styles.css' // antes do App: o CSS de cada tela precisa vir depois do geral
import { App } from './App.tsx'
import { watchKeyboard } from './lib/keyboard.ts'

watchKeyboard()

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
)
