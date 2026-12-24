// Conta nova não tem banco: as telas levam ao cadastro do primeiro, que vira o principal.
import { useState, type ReactNode } from 'react'
import type { State } from '../lib/types.ts'
import { BankDialog } from './BankDialog.tsx'

export function FirstBank({ data, children }: { data: State; children: ReactNode }) {
  const [adding, setAdding] = useState(false)
  return (
    <section className="glass empty-card">
      <h2>Cadastre o primeiro banco</h2>
      <p>{children}</p>
      <button type="button" className="primary" onClick={() => setAdding(true)}>Adicionar banco</button>
      {adding && <BankDialog data={data} onClose={() => setAdding(false)} />}
    </section>
  )
}
