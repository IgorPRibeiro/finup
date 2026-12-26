// Microfone do lançamento rápido: grava até 15 s, transcreve e abre o lançamento para revisão.
import { useEffect, useRef, useState } from 'react'
import { ApiError, sendVoice } from '../lib/api.ts'
import { todayISO } from '../lib/format.ts'
import type { State } from '../lib/types.ts'
import { MAX_SECONDS, microphoneError, recordingFormat, voiceDraft, voiceError, type Draft } from '../lib/voice.ts'
import { store } from '../store.ts'
import { Icon } from './Icon.tsx'

type Take = { abort: AbortController; stream?: MediaStream; recorder?: MediaRecorder }
type Phase = 'idle' | 'starting' | 'recording' | 'sending'
export type Review = { draft: Draft; heard: string }

const release = (take: Take) => take.stream?.getTracks().forEach((track) => track.stop())

type Props = { data: State; onNeedBank: () => void; onReview: (review: Review) => void }

export function VoiceButton({ data, onNeedBank, onReview }: Props) {
  const [format] = useState(recordingFormat)
  const [phase, setPhase] = useState<Phase>('idle')
  const [left, setLeft] = useState(MAX_SECONDS)
  const current = useRef<Take | null>(null) // a gravação que ainda vale; cancelar troca
  const button = useRef<HTMLButtonElement>(null)

  function cancel() {
    const take = current.current
    current.current = null
    if (!take) return
    take.abort.abort()
    release(take)
    setPhase('idle')
  }

  function stop() {
    const recorder = current.current?.recorder
    if (recorder && recorder.state !== 'inactive') recorder.stop()
  }

  // Trocar de tela ou sair solta o microfone.
  useEffect(() => cancel, [])

  useEffect(() => {
    if (phase !== 'recording') return
    const end = Date.now() + MAX_SECONDS * 1000
    setLeft(MAX_SECONDS)
    const timer = setInterval(() => {
      const seconds = Math.ceil((end - Date.now()) / 1000)
      setLeft(Math.max(0, seconds))
      if (seconds <= 0) stop()
    }, 200)
    return () => clearInterval(timer)
  }, [phase])

  async function send(take: Take, audio: Blob) {
    // Microfone tomado (ligação, outro app): o Safari entrega um arquivo vazio.
    if (!audio.size) {
      current.current = null
      setPhase('idle')
      return store.notify('O microfone não gravou nada. Tente de novo ou digite o lançamento.')
    }
    setPhase('sending')
    try {
      const reply = await sendVoice(audio, take.abort.signal)
      if (current.current !== take) return
      onReview({ draft: voiceDraft(reply, data.categories, todayISO()), heard: reply.transcript })
    } catch (error) {
      if (current.current !== take) return
      // Sessão vencida: a conferência da sessão leva para Entrar.
      if (error instanceof ApiError && error.status === 401) void store.start()
      else store.notify(voiceError(error))
    }
    current.current = null
    setPhase('idle')
  }

  async function start() {
    if (!data.banks.length) return onNeedBank()
    const take: Take = { abort: new AbortController() }
    current.current = take
    store.closeToast()
    setPhase('starting')
    try {
      take.stream = await navigator.mediaDevices.getUserMedia({ audio: true })
      // Cancelado enquanto o navegador pedia permissão.
      if (current.current !== take) return release(take)
      const recorder = new MediaRecorder(take.stream, { mimeType: format })
      const chunks: Blob[] = []
      recorder.ondataavailable = (event) => chunks.push(event.data)
      recorder.onstop = () => {
        release(take)
        if (current.current === take) void send(take, new Blob(chunks, { type: 'audio/mp4' }))
      }
      recorder.start()
      take.recorder = recorder
      setPhase('recording')
    } catch (error) {
      release(take)
      if (current.current !== take) return
      current.current = null
      setPhase('idle')
      store.notify(microphoneError(error))
    }
  }

  if (!format) return null
  const recording = phase === 'recording'
  const status = { idle: '', starting: 'Abrindo o microfone…', recording: 'Gravando', sending: 'Transcrevendo…' }[phase]

  return (
    <>
      <button
        ref={button}
        type="button"
        className={recording ? 'mic recording' : 'mic'}
        aria-label={recording ? 'Parar gravação' : 'Falar lançamento'}
        // aria-disabled em vez de disabled: o foco fica no botão e o diálogo o devolve aqui.
        aria-disabled={phase === 'starting' || phase === 'sending'}
        onClick={recording ? stop : phase === 'idle' ? start : undefined}
      >
        <Icon d={recording ? 'M7 7h10v10H7z' : 'M4 10v4M8 6v12M12 3v18M16 7v10M20 10v4'} width={2.4} />
      </button>
      {/* Sempre na página, para o leitor de tela anunciar a troca de estado, mas não a contagem. */}
      <span className="sr-only" role="status">{status}</span>
      {phase !== 'idle' && (
        <div className="voice-status">
          <span aria-hidden="true">{status}</span>
          {recording && <span className="tabular" aria-hidden="true">{left} s</span>}
          <button type="button" className="link" onClick={() => { cancel(); button.current?.focus() }}>Cancelar</button>
        </div>
      )}
    </>
  )
}
