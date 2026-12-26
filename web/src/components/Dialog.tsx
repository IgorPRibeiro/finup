import { useId, useLayoutEffect, useRef, type ReactNode } from 'react'

// O Safari não foca o botão tocado; sem guardá-lo o foco não teria para onde voltar.
let clicked: HTMLElement | null = null
document.addEventListener('click', (event) => (clicked = (event.target as Element).closest('button')), true)

type Props = { title: string; onClose: () => void; children: ReactNode }

/**
 * <dialog> nativo: prende o foco, fecha no Esc e devolve o foco a quem abriu.
 * Montado = aberto. O foco inicial vai para o filho com `data-autofocus` ou para o título.
 */
export function Dialog({ title, onClose, children }: Props) {
  const ref = useRef<HTMLDialogElement>(null)
  const heading = useRef<HTMLHeadingElement>(null)
  const downOutside = useRef(false)
  const titleId = useId()

  // Layout effect: o close() precisa rodar com o elemento ainda na página para devolver o foco.
  useLayoutEffect(() => {
    const dialog = ref.current!
    const focused = document.activeElement
    // Sem foco num controle, o Safari deixa o foco no body ou no <main> em volta: vale o que foi tocado.
    const opener = focused?.matches('button, a, input, select') ? (focused as HTMLElement) : clicked
    // No iPhone o teclado empurra a página atrás do diálogo; ao fechar ela volta para onde estava.
    const scrolled = window.scrollY
    // Com barra de rolagem sempre visível, travar a página a alarga: a folga evita o pulo para o lado.
    const root = document.documentElement
    root.style.paddingRight = `${window.innerWidth - root.clientWidth}px`
    dialog.showModal()
    ;(dialog.querySelector<HTMLElement>('[data-autofocus]') ?? heading.current)?.focus()
    return () => {
      dialog.close()
      root.style.paddingRight = ''
      opener?.focus({ preventScroll: true })
      // Só depois do commit se sabe se quem abriu sumiu (item excluído, menu + fechado): aí vai ao título.
      queueMicrotask(() => {
        if (!opener?.isConnected || document.activeElement === document.body) document.getElementById('titulo')?.focus({ preventScroll: true })
      })
      window.scrollTo(0, scrolled)
    }
  }, [])

  return (
    <dialog
      ref={ref}
      className="dialog"
      aria-labelledby={titleId}
      onCancel={(event) => {
        event.preventDefault()
        onClose()
      }}
      // O Chrome fecha sozinho no segundo Esc, mesmo com preventDefault.
      onClose={() => !ref.current?.open && onClose()}
      onPointerDown={(event) => (downOutside.current = event.target === ref.current)}
      onClick={(event) => downOutside.current && event.target === ref.current && onClose()}
    >
      <div className="dialog-box">
        <h2 ref={heading} id={titleId} tabIndex={-1}>{title}</h2>
        {children}
      </div>
    </dialog>
  )
}
