import type { Toast as ToastData } from '../lib/types.ts'
import { Icon } from './Icon.tsx'

type Props = { toast: ToastData | null; onUndo: () => void; onClose: () => void }

export function Toast({ toast, onUndo, onClose }: Props) {
  // O botão some junto com o aviso; o foco vai para o título em vez de se perder.
  const then = (action: () => void) => () => {
    action()
    document.getElementById('titulo')?.focus({ preventScroll: true })
  }
  return (
    <div className="toast-area" role="status">
      {toast && (
        <div className="toast">
          <span>{toast.text}</span>
          {toast.undo && <button type="button" className="toast-undo" onClick={then(onUndo)}>Desfazer</button>}
          <button type="button" className="toast-close" aria-label="Fechar aviso" onClick={then(onClose)}>
            <Icon d="M6 6l12 12M18 6 6 18" size={16} width={2.6} />
          </button>
        </div>
      )}
    </div>
  )
}
