import type { ReactNode } from 'react'

type Props = { pressed: boolean; onClick: () => void; children: ReactNode; disabled?: boolean }

export function Chip({ pressed, onClick, children, disabled }: Props) {
  return (
    <button type="button" className="chip" aria-pressed={pressed} disabled={disabled} onClick={onClick}>
      {children}
    </button>
  )
}
