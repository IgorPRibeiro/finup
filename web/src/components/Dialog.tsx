import { useId, useLayoutEffect, useRef, type ReactNode } from 'react'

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
    const opener = document.activeElement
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
      // Se quem abriu sumiu (ex.: item excluído), o foco vai para o título da tela.
      if (!opener?.isConnected) document.getElementById('titulo')?.focus()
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
