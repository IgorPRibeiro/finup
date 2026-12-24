import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'

// Mesma origem em produção (vercel.json); em desenvolvimento o Vite encaminha para a API local.
const api = process.env.API_URL ?? 'http://localhost:3000'

export default defineConfig({
  plugins: [react()],
  server: { proxy: { '/v1': api, '/health': api } },
})
