import assert from 'node:assert/strict'
import { test } from 'node:test'
import { ApiError } from '../src/lib/api.ts'
import type { Category } from '../src/lib/types.ts'
import { microphoneError, recordingFormat, voiceDraft, voiceError } from '../src/lib/voice.ts'

const categories: Category[] = ['alim', 'salario', 'outros'].map((id) => ({ id, name: id, icon: 'dots', color: '#AEAEB2', kind: id === 'salario' ? 'receita' : id === 'alim' ? 'gasto' : 'ambos' }))

test('a resposta da voz vira rascunho com sinal, categoria e data', () => {
  const spoken = { transcript: 'gastei quinze reais na padaria', entry: { kind: 'expense' as const, amount: '15.00', description: 'padaria', date: null } }
  assert.deepEqual(voiceDraft(spoken, categories, '2026-12-24'), { name: 'Padaria', date: '2026-12-24', cents: -1500, categoryId: 'alim' })
  const income = { transcript: 'recebi o salário', entry: { kind: 'income' as const, amount: '5200.00', description: 'Salário', date: '2026-12-05' } }
  assert.deepEqual(voiceDraft(income, categories, '2026-12-24'), { name: 'Salário', date: '2026-12-05', cents: 520_000, categoryId: 'salario' })
})

test('cada falha da voz tem sua mensagem', () => {
  assert.match(voiceError(new ApiError(422, 'audio_too_long')), /passou de 15 segundos/)
  assert.match(voiceError(new ApiError(422, 'not_an_entry', 'bom dia')), /Ouvi “bom dia”/)
  assert.match(voiceError(new TypeError('offline')), /Não consegui transcrever/)
  assert.match(microphoneError(Object.assign(new Error(), { name: 'NotAllowedError' })), /bloqueado/)
})

test('sem suporte a gravação não há formato (e o botão não aparece)', () => {
  assert.equal(recordingFormat(), undefined)
})
