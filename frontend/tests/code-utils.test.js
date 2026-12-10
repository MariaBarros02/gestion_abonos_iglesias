import assert from 'node:assert/strict'
import { test } from 'node:test'

import { DEFAULT_CODE_LENGTH, MAX_CODE_LENGTH, MIN_CODE_LENGTH, normalizeCode, randomCode } from '../src/code-utils.js'

test('los códigos generados respetan longitudes entre 6 y 32', () => {
  for (const length of [MIN_CODE_LENGTH, DEFAULT_CODE_LENGTH, MAX_CODE_LENGTH]) {
    const values = new Set(Array.from({ length: 200 }, () => randomCode(length)))
    assert.equal(values.size, 200)
    for (const value of values) {
      assert.equal(value.length, length)
      assert.match(value, /^[A-Z0-9]{6,32}$/)
    }
  }
  for (const length of [5, 33, 8.5]) assert.throws(() => randomCode(length), RangeError)
})

test('la entrada manual se normaliza al formato permitido', () => {
  assert.equal(normalizeCode('ab-12 ñ!'), 'AB12')
  assert.equal(normalizeCode('a'.repeat(40)).length, MAX_CODE_LENGTH)
})
