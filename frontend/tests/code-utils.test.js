import assert from 'node:assert/strict'
import { test } from 'node:test'

import { CODE_LENGTH, normalizeCode, randomCode } from '../src/code-utils.js'

test('los códigos generados tienen 32 letras mayúsculas o números', () => {
  const values = new Set(Array.from({ length: 200 }, randomCode))
  assert.equal(values.size, 200)
  for (const value of values) assert.match(value, /^[A-Z0-9]{32}$/)
  assert.equal(CODE_LENGTH, 32)
})

test('la entrada manual se normaliza al formato permitido', () => {
  assert.equal(normalizeCode('ab-12 ñ!'), 'AB12')
  assert.equal(normalizeCode('a'.repeat(40)).length, CODE_LENGTH)
})
