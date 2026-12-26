// No iPhone o teclado não encolhe a página, só a área visível (visualViewport). Aqui a
// altura coberta vira variável de CSS, e o campo em foco vai para a parte que sobrou.
type View = { height: number; offsetTop: number; scale: number }

/** Pixels cobertos pelo teclado. Com zoom de pinça a área visível também encolhe e não conta. */
export function keyboardHeight(pageHeight: number, view: View): number {
  return view.scale > 1.01 ? 0 : Math.max(0, Math.round(pageHeight - view.height - view.offsetTop))
}

export function watchKeyboard() {
  const view = window.visualViewport
  if (!view) return
  const root = document.documentElement
  const update = () => {
    const height = keyboardHeight(window.innerHeight, view)
    root.style.setProperty('--keyboard', `${height}px`)
    root.style.setProperty('--view', `${Math.round(view.height)}px`)
    root.toggleAttribute('data-keyboard', height > 0)
  }
  // Só quando o teclado abre ou o foco muda: rolar com o dedo não pode puxar a tela de volta.
  const reveal = () => {
    update()
    const field = document.activeElement
    if (root.hasAttribute('data-keyboard') && field instanceof HTMLInputElement) {
      requestAnimationFrame(() => field.scrollIntoView({ block: 'nearest' }))
    }
  }
  view.addEventListener('resize', reveal)
  view.addEventListener('scroll', update)
  document.addEventListener('focusin', reveal)
}
