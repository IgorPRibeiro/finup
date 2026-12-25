import { useSyncExternalStore } from 'react'
import { api } from './lib/api.ts'
import { createStore } from './lib/store.ts'

export const store = createStore(api)
export const useStore = () => useSyncExternalStore(store.subscribe, store.snapshot)
