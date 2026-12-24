import type { ReactNode } from 'react'

type Props = { pressed: boolean; onClick: () => void; children: ReactNode }

export function Chip({ pressed, onClick, children }: Props) {
  return (
    <button type="button" className="chip" aria-pressed={pressed} onClick={onClick}>
      {children}
    </button>
  )
}
