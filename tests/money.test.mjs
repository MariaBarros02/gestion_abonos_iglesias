import assert from 'node:assert/strict'
import test from 'node:test'

import { formatMoney, parseMoney } from '../frontend/src/money.js'

test('los importes colombianos se convierten al decimal exacto enviado al API', () => {
  assert.equal(parseMoney('1000'), '1000.00')
  assert.equal(parseMoney('1.000,00'), '1000.00')
  assert.equal(parseMoney('1.234.567,89'), '1234567.89')
  assert.equal(parseMoney('1000.50'), '1000.50')
  assert.equal(parseMoney('0,50'), '0.50')
  assert.equal(parseMoney('', true), '')
  assert.equal(parseMoney('0', true), '0.00')
})

test('el valor visible distingue miles y centavos', () => {
  assert.equal(formatMoney('1000.00'), '1.000,00')
  assert.equal(formatMoney('1234567.89'), '1.234.567,89')
})

test('se rechazan cantidades ambiguas, negativas o fuera de numeric(18,2)', () => {
  for (const input of ['0', '-1000', '1,234', '1.2.34', '1.000,000', '1a00', '12345678901234567']) {
    assert.equal(parseMoney(input), null, input)
  }
})
