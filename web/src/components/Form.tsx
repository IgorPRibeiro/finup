// Peças comuns dos diálogos de cadastro e edição.
import { createContext, useContext, useEffect, useRef, useState, type InputHTMLAttributes, type ReactNode } from 'react'
import { Chip } from './Chip.tsx'
import { Dialog } from './Dialog.tsx'
import { store } from '../store.ts'
import { COLORS } from './Icon.tsx'

export type FormError = { message: string; field?: string } | null

// O erro do diálogo chega ao campo que o causou.
const ErrorContext = createContext<FormError>(null)

type FieldProps = InputHTMLAttributes<HTMLInputElement> & { label: string; name: string }

export function Field({ label, name, className, ...input }: FieldProps) {
  const invalid = useContext(ErrorContext)?.field === name
  return (
    <label className="form-field">
      <span>{label}</span>
      <input className={className ? `field ${className}` : 'field'} name={name} aria-invalid={invalid} aria-describedby={invalid ? 'erro-do-formulario' : undefined} {...input} />
    </label>
  )
}

export function Group({ label, children, className = 'chips' }: { label: string; children: ReactNode; className?: string }) {
  return (
    <div className="form-field" role="group" aria-label={label}>
      <span aria-hidden="true">{label}</span>
      <div className={className}>{children}</div>
    </div>
  )
}

export function Choices<T extends string>({ label, value, options, onChange }: { label: string; value: T; options: [T, string][]; onChange: (value: T) => void }) {
  return (
    <Group label={label}>
      {options.map(([option, text]) => (
        <Chip key={option} pressed={option === value} onClick={() => onChange(option)}>{text}</Chip>
      ))}
    </Group>
  )
}

export function ColorPicker({ value, onChange }: { value: string; onChange: (color: string) => void }) {
  return (
    <Group label="Cor" className="swatches">
      {COLORS.map(([color, label]) => (
        <button key={color} type="button" aria-label={label} aria-pressed={color === value} onClick={() => onChange(color)}>
          <span style={{ background: color }} />
        </button>
      ))}
    </Group>
  )
}

type Props = {
  title: string
  onClose: () => void
  /** Devolve o erro a mostrar, ou nada quando salvou (e então o diálogo fecha). */
  onSave: (form: FormData) => FormError | void
  remove?: { confirm: string; run: () => FormError | void }
  children: ReactNode
}

export function FormDialog({ title, onClose, onSave, remove, children }: Props) {
  const [error, setError] = useState<FormError>(null)
  const [confirming, setConfirming] = useState(false)
  const form = useRef<HTMLFormElement>(null)

  // O aviso anterior ficaria atrás do diálogo.
  useEffect(() => store.closeToast(), [])

  useEffect(() => {
    if (error) form.current?.querySelector<HTMLElement>('[aria-invalid=true]')?.focus()
  }, [error])

  const finish = (failure: FormError | void) => (failure ? setError({ ...failure }) : onClose())

  return (
    <Dialog title={title} onClose={onClose}>
      <form
        ref={form}
        noValidate
        onChange={() => setError(null)}
        onSubmit={(event) => {
          event.preventDefault()
          finish(onSave(new FormData(event.currentTarget)))
        }}
      >
        <ErrorContext value={error}>{children}</ErrorContext>
        {/* Erro e confirmação ficam junto dos botões: no celular a barra é fixa e não somem na rolagem. */}
        <div className="dialog-actions">
          {error && <p id="erro-do-formulario" className="form-error" role="alert">{error.message}</p>}
          {remove && confirming && (
            <div className="form-confirm">
              <p>{remove.confirm}</p>
              <div className="chips">
                <button type="button" className="secondary danger" onClick={() => finish(remove.run())}>Excluir</button>
                {/* O foco não pode cair no vazio nem no botão que apaga. */}
                <button type="button" className="secondary" autoFocus onClick={() => setConfirming(false)}>Manter</button>
              </div>
            </div>
          )}
          {remove && !confirming && <button type="button" className="link remove" onClick={() => setConfirming(true)}>Excluir</button>}
          <button type="button" className="secondary" onClick={onClose}>Cancelar</button>
          <button type="submit" className="primary">Salvar</button>
        </div>
      </form>
    </Dialog>
  )
}
