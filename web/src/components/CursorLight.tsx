import { useEffect, useRef } from 'react'

/**
 * Luz atrás do vidro que segue o cursor; cada `.glass` recebe a posição em --x/--y.
 * Parada com "reduzir movimento" e em telas de toque.
 */
export function CursorLight() {
  const light = useRef<HTMLDivElement>(null)
  const redraw = useRef(() => {})

  useEffect(() => {
    const element = light.current!
    const calm = window.matchMedia('(prefers-reduced-motion: reduce)')
    let x = Math.min(620, window.innerWidth * 0.5), y = 200, tx = x, ty = y, frame = 0
    let pointer: { x: number; y: number } | null = null

    const draw = () => {
      const origin = element.parentElement!.getBoundingClientRect()
      const cards = Array.from(document.querySelectorAll<HTMLElement>('.glass'), (card) => [card, card.getBoundingClientRect()] as const)
      element.style.transform = `translate(${x}px, ${y}px)`
      for (const [card, box] of cards) {
        card.style.setProperty('--x', `${x - (box.left - origin.left)}px`)
        card.style.setProperty('--y', `${y - (box.top - origin.top)}px`)
      }
    }
    const step = () => {
      x += (tx - x) * 0.1
      y += (ty - y) * 0.1
      draw()
      frame = Math.abs(tx - x) + Math.abs(ty - y) > 0.5 ? requestAnimationFrame(step) : 0
    }
    const aim = () => {
      if (!pointer || calm.matches) return
      const origin = element.parentElement!.getBoundingClientRect()
      tx = pointer.x - origin.left
      ty = pointer.y - origin.top
      if (!frame) frame = requestAnimationFrame(step)
    }
    const move = (event: PointerEvent) => {
      if (event.pointerType === 'touch') return
      pointer = { x: event.clientX, y: event.clientY }
      aim()
    }

    window.addEventListener('pointermove', move, { passive: true })
    window.addEventListener('scroll', aim, { passive: true })
    window.addEventListener('resize', draw)
    redraw.current = draw
    return () => {
      cancelAnimationFrame(frame)
      window.removeEventListener('pointermove', move)
      window.removeEventListener('scroll', aim)
      window.removeEventListener('resize', draw)
    }
  }, [])

  // Cartões novos (troca de tela) recebem a posição atual.
  useEffect(() => redraw.current())

  return (
    <div className="light-layer" aria-hidden="true">
      <div ref={light} className="light" />
    </div>
  )
}
