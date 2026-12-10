import assert from 'node:assert/strict'
import { test } from 'node:test'

import { policyAt } from '../src/minor-policy.js'

test('elige la política publicada al momento exacto de la autorización', () => {
  const policies = [
    { id: 2, version: '2', publicada: '2026-12-10T14:11:30Z' },
    { id: 1, version: '1', publicada: '2026-11-01T00:00:00Z' },
  ]
  assert.equal(policyAt(policies, '2026-12-10T14:11:00Z').id, 1)
  assert.equal(policyAt(policies, '2026-12-10T14:11:30Z').id, 2)
  assert.equal(policyAt(policies, '2026-10-01T00:00:00Z'), null)
  assert.equal(policyAt(policies, ''), null)
})
