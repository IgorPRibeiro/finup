import assert from 'node:assert/strict'
import { test } from 'node:test'
import { heading, routeFrom } from '../src/lib/routes.ts'

test('endereço escolhe a tela e o desconhecido cai no Início', () => {
  assert.equal(routeFrom('#extrato'), 'extrato')
  assert.equal(routeFrom('#compras'), 'compras')
  assert.equal(routeFrom(''), 'inicio')
  assert.equal(routeFrom('#nada'), 'inicio')
  assert.deepEqual(heading('inicio', new Date(2026, 10, 14)), { title: 'Novembro', sub: 'Sábado, 14 de novembro de 2026' })
})
