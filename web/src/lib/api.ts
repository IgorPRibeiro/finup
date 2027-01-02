import type { Changes, State } from './types.ts'

export class ApiError extends Error {
  status: number
  code: string
  /** Só a voz devolve: o que foi ouvido quando não é um lançamento. */
  transcript?: string
  constructor(status: number, code: string, transcript?: string) {
    super(code)
    this.status = status
    this.code = code
    this.transcript = transcript
  }
}

async function failure(response: Response): Promise<ApiError> {
  const body = await response.json().catch(() => null)
  return new ApiError(response.status, body?.error ?? '', body?.transcript)
}

export type VoiceReply = {
  transcript: string
  entry: { kind: 'expense' | 'income'; amount: string; description: string; date: string | null }
}

async function request<T>(method: string, path: string, body?: unknown): Promise<T> {
  const response = await fetch(path, {
    method,
    // A API exige JSON em toda escrita, inclusive sem corpo (proteção contra outros sites).
    headers: method === 'GET' ? undefined : { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(20_000),
  })
  if (!response.ok) throw await failure(response)
  return (response.status === 204 ? undefined : await response.json()) as T
}

/** Áudio MP4 para transcrever; não grava nada. */
export async function sendVoice(audio: Blob, cancel: AbortSignal): Promise<VoiceReply> {
  const response = await fetch('/v1/voice-entries', {
    method: 'POST',
    headers: { 'Content-Type': 'audio/mp4' },
    body: audio,
    signal: AbortSignal.any([cancel, AbortSignal.timeout(45_000)]), // a API faz duas chamadas de até 20 s
  })
  if (!response.ok) throw await failure(response)
  return response.json()
}

export const api = {
  session: () => request<{ email: string }>('GET', '/v1/session'),
  signIn: (email: string, password: string) => request<void>('POST', '/v1/session', { email, password }),
  signOut: () => request<void>('DELETE', '/v1/session'),
  // A API antiga não manda `shopping`, e o site pode ir ao ar antes dela.
  load: async (): Promise<State> => {
    const state = await request<State>('GET', '/v1/state')
    return { ...state, shopping: state.shopping ?? [] }
  },
  send: (changes: Changes) => request<{ skipped: string[] }>('POST', '/v1/changes', changes),
}
export type Api = typeof api
