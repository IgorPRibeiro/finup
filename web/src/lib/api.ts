import type { Changes, State } from './types.ts'

export class ApiError extends Error {
  status: number
  constructor(status: number, code: string) {
    super(code)
    this.status = status
  }
}

async function request<T>(method: string, path: string, body?: unknown): Promise<T> {
  const response = await fetch(path, {
    method,
    // A API exige JSON em toda escrita, inclusive sem corpo (proteção contra outros sites).
    headers: method === 'GET' ? undefined : { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(20_000),
  })
  if (!response.ok) {
    const error = await response.json().catch(() => null)
    throw new ApiError(response.status, error?.error ?? '')
  }
  return (response.status === 204 ? undefined : await response.json()) as T
}

export const api = {
  session: () => request<{ email: string }>('GET', '/v1/session'),
  signIn: (email: string, password: string) => request<void>('POST', '/v1/session', { email, password }),
  signOut: () => request<void>('DELETE', '/v1/session'),
  load: () => request<State>('GET', '/v1/state'),
  send: (changes: Changes) => request<{ skipped: string[] }>('POST', '/v1/changes', changes),
}
export type Api = typeof api
