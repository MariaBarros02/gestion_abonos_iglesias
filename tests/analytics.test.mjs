import assert from 'node:assert/strict'
import test from 'node:test'
import { cop, periodRange, ratio } from '../frontend/src/analytics.js'

test('el formato COP evita redondear montos numeric(18,2)', () => {
  assert.equal(cop('1234567890123456.00'), '$ 1.234.567.890.123.456,00')
  assert.equal(cop('125000.50'), '$ 125.000,50')
  assert.equal(cop('0.00'), '$ 0,00')
  assert.equal(cop(null), '—')
})

test('los periodos usan días civiles de la institución y respetan cambios de año', () => {
  const now = new Date('2026-01-05T15:00:00Z')
  assert.deepEqual(periodRange('mes_anterior', now, 'America/Bogota'),
    { desde:'2025-12-01', hasta:'2025-12-31' })
  assert.deepEqual(periodRange('este_mes', now, 'America/Bogota'),
    { desde:'2026-01-01', hasta:'2026-01-05' })
  assert.deepEqual(periodRange('7d', now, 'America/Bogota'),
    { desde:'2025-12-30', hasta:'2026-01-05' })
})

test('no hay porcentajes ficticios sin denominador', () => {
  assert.equal(ratio(10,0), null)
  assert.equal(ratio(25,100), 25)
})
