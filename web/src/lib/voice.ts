// Lançamento por voz: o que o navegador grava, o rascunho para revisão e as mensagens de erro.
// O reconhecimento do próprio navegador ficou de fora: o Chrome manda o áudio ao Google.
import { ApiError, type VoiceReply } from './api.ts'
import { guess, parseCents } from './quickEntry.ts'
import type { Category, Transaction } from './types.ts'

export const MAX_SECONDS = 15
const FORMATS = ['audio/mp4;codecs=mp4a.40.2', 'audio/mp4'] // a API só aceita MP4

/** `undefined` quando o navegador não grava em MP4 ou não dá acesso ao microfone. */
export function recordingFormat(): string | undefined {
  if (!globalThis.navigator?.mediaDevices?.getUserMedia || !globalThis.MediaRecorder) return undefined
  return FORMATS.find((format) => MediaRecorder.isTypeSupported(format))
}

export type Draft = Pick<Transaction, 'name' | 'date' | 'cents' | 'categoryId'>

export function voiceDraft({ transcript, entry }: VoiceReply, categories: Category[], today: string): Draft {
  const kind = entry.kind === 'income' ? 'receita' : 'gasto'
  const value = Math.abs(parseCents(entry.amount) ?? 0)
  const name = entry.description.trim().slice(0, 200)
  return {
    name: name.charAt(0).toUpperCase() + name.slice(1),
    date: entry.date && /^\d{4}-\d\d-\d\d$/.test(entry.date) ? entry.date : today,
    cents: kind === 'gasto' ? -value : value,
    categoryId: guess(`${name} ${transcript}`, kind, categories),
  }
}

/** Erro do `getUserMedia` ou do `MediaRecorder`. */
export function microphoneError(error: unknown): string {
  const name = error instanceof Error ? error.name : ''
  if (name === 'NotAllowedError' || name === 'SecurityError') return 'O microfone está bloqueado. Libere o acesso nas configurações do site e tente de novo.'
  if (name === 'NotFoundError') return 'Nenhum microfone encontrado.'
  return 'Não consegui usar o microfone. Digite o lançamento.'
}

export function voiceError(error: unknown): string {
  if (error instanceof ApiError) {
    if (error.code === 'audio_too_long' || error.code === 'audio_too_large') return `O áudio passou de ${MAX_SECONDS} segundos. Grave uma frase mais curta.`
    if (error.code === 'not_an_entry') {
      const heard = error.transcript ? `Ouvi “${error.transcript}”, que não parece um lançamento.` : 'Não ouvi um lançamento.'
      return `${heard} Tente “gastei 45 reais de Uber”.`
    }
  }
  return 'Não consegui transcrever o áudio. Tente de novo ou digite o lançamento.'
}
