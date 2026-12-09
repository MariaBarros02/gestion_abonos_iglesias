import { test } from 'node:test'
import { strict as assert } from 'node:assert'

import { ageOnDate } from '../src/registrationAge.js'

test('detects the legal-age boundary on the church date', () => {
  assert.equal(ageOnDate('2008-12-10', '2026-12-09'), 17)
  assert.equal(ageOnDate('2008-12-09', '2026-12-09'), 18)
  assert.equal(ageOnDate('2026-12-10', '2026-12-09'), -1)
  assert.equal(ageOnDate('', '2026-12-09'), null)
})

test('leap-day birthdays become a year older after February', () => {
  assert.equal(ageOnDate('2008-02-29', '2026-02-28'), 17)
  assert.equal(ageOnDate('2008-02-29', '2026-03-01'), 18)
})
