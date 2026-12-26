import assert from 'node:assert/strict'
import { test } from 'node:test'
import { keyboardInsets } from '../src/lib/keyboard.ts'

const view = (height: number, offsetTop = 0, scale = 1) => ({ height, offsetTop, scale })

test('teclado aberto: a folga é o teclado, o diálogo sobe só o que ainda cobre o pé', () => {
  assert.deepEqual(keyboardInsets(699, view(395, 8)), { covered: 304, below: 296 })
})

test('rolar a página não muda a folga (senão o Safari volta a rolagem)', () => {
  assert.equal(keyboardInsets(699, view(369, 330)).covered, 330)
  assert.equal(keyboardInsets(699, view(369, 330)).below, 0)
})

test('sem teclado, barra pequena e zoom de pinça não contam', () => {
  for (const open of [view(699), view(649), view(350, 0, 2)]) assert.deepEqual(keyboardInsets(699, open), { covered: 0, below: 0 })
})
