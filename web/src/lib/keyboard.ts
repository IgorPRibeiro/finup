// No iPhone o teclado não encolhe a página, só a área visível (visualViewport). Aqui a
// altura coberta vira variável de CSS, e o campo em foco vai para a parte que sobrou.
type View = { height: number; offsetTop: number; scale: number }

const TOP = 56 // sobra para o rótulo do campo

/**
 * `covered` é a altura do teclado: a folga de que a página precisa, que não pode mudar
 * quando ela rola. `below` é o que ainda cobre o pé da tela, para o diálogo fixo subir.
 */
export function keyboardInsets(pageHeight: number, view: View): { covered: number; below: number } {
  // Com zoom de pinça a área visível também encolhe; barras pequenas não são teclado.
  const height = view.scale > 1.01 ? 0 : Math.round(pageHeight - view.height)
  if (height <= 100) return { covered: 0, below: 0 }
  return { covered: height, below: Math.max(0, height - Math.round(view.offsetTop)) }
}

export function watchKeyboard() {
  const view = window.visualViewport
  if (!view) return
  const root = document.documentElement
  const update = () => {
    const { covered, below } = keyboardInsets(window.innerHeight, view)
    root.style.setProperty('--keyboard', `${covered}px`)
    root.style.setProperty('--below', `${below}px`)
    root.style.setProperty('--view', `${Math.round(view.height)}px`)
    root.toggleAttribute('data-keyboard', covered > 0)
  }
  // Só quando o teclado abre ou o foco muda: rolar com o dedo não pode puxar a tela de volta.
  // A espera deixa o Safari terminar a rolagem dele, que passaria por cima desta.
  let waiting = 0
  const reveal = () => {
    update()
    clearTimeout(waiting)
    waiting = window.setTimeout(() => {
      const field = document.activeElement
      if (!root.hasAttribute('data-keyboard') || !(field instanceof HTMLInputElement)) return
      // O diálogo já encolheu: basta o mínimo. Na página o scrollIntoView do Safari não anda
      // com o campo atrás do teclado, então a janela rola até ele ficar no alto.
      if (field.closest('dialog')) field.scrollIntoView({ block: 'nearest' })
      else window.scrollBy(0, field.getBoundingClientRect().top - TOP)
    }, 350)
  }
  view.addEventListener('resize', reveal)
  view.addEventListener('scroll', update)
  document.addEventListener('focusin', reveal)
}
