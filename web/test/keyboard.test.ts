import assert from 'node:assert/strict'
import { test } from 'node:test'
import { keyboardHeight } from '../src/lib/keyboard.ts'

test('teclado aberto: a parte coberta é o que falta abaixo da área visível', () => {
  assert.equal(keyboardHeight(699, { height: 395, offsetTop: 8, scale: 1 }), 296)
})

test('sem teclado, nunca negativo, e o zoom de pinça não conta', () => {
  assert.equal(keyboardHeight(699, { height: 699, offsetTop: 0, scale: 1 }), 0)
  assert.equal(keyboardHeight(699, { height: 697, offsetTop: 6, scale: 1 }), 0)
  assert.equal(keyboardHeight(699, { height: 350, offsetTop: 0, scale: 2 }), 0)
})
