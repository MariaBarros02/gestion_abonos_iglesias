import { expect, test } from '@playwright/test'

test('Abonos y movimientos: límites 0, 1, 10, 11 y 21, filtro global y página válida', async ({ page }) => {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 14, rol: 'pastoral', nombre: 'Pastoral QA' }),
  }))
  await page.route('**/api/v1/admin/abonos/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ moneda: 'COP', zona: 'America/Bogota',
      recaudos: [], participantes: [], integrantes: [], medios: [] }),
  }))
  let count = 0
  const recorded = []
  const makeRow = i => ({
    id: 1000-i, beneficiario: i === 0 ? 'Único Movimiento' : 'Integrante QA',
    recaudo: 'Recaudo QA', monto: '1000.00', moneda: 'COP', tipo: 'abono',
    fecha_recepcion: '2026-11-20', precision_recepcion: 'EXACT',
    registrado: '2026-11-20T12:00:00-05:00', participante_id: 5,
  })
  await page.route('**/api/v1/admin/abonos/movimientos?**', route => {
    const params = new URL(route.request().url()).searchParams
    const offset = Number(params.get('offset'))
    const limit = Number(params.get('limite'))
    recorded.push({ offset, limit, q: params.get('q') })
    const rows = Array.from({ length: count }, (_, i) => makeRow(i))
      .filter(row => !params.get('q') || row.beneficiario.toLowerCase().includes(params.get('q').toLowerCase()))
    return route.fulfill({ status: 200, contentType: 'application/json',
      body: JSON.stringify({ total: rows.length, items: rows.slice(offset, offset+limit) }) })
  })
  for (const size of [0, 1, 10, 11, 21]) {
    count = size
    await page.goto('/admin/abonos?lang=es')
    const pagination = page.getByRole('navigation', { name: 'Páginas de movimientos' })
    await expect(pagination).toContainText('de '+size)
    const rows = page.locator('.payments-history .payments-movements-table tbody tr')
    await expect(rows).toHaveCount(size === 0 ? 1 : Math.min(10, size))
    expect(recorded.at(-1)).toMatchObject({ offset: 0, limit: 10 })
    if (size <= 10) {
      await expect(pagination.getByRole('button', { name: 'Siguiente' })).toHaveCount(0)
    } else {
      await expect(pagination.getByRole('button', { name: 'Página 2' })).toBeVisible()
      await pagination.getByRole('button', { name: 'Página 2' }).click()
      await expect(pagination.getByRole('button', { name: 'Página 2' })).toHaveAttribute('aria-current', 'page')
      await expect(rows).toHaveCount(Math.min(10, size-10))
      expect(recorded.at(-1)).toMatchObject({ offset: 10, limit: 10 })
    }
  }
  const search = page.getByRole('searchbox', { name: /Buscar movimientos/ })
  await search.fill('Único')
  const pagination = page.getByRole('navigation', { name: 'Páginas de movimientos' })
  await expect(pagination).toContainText('de 1')
  await expect(pagination).toContainText('Mostrando 1–1')
  expect(recorded.at(-1)).toMatchObject({ offset: 0, limit: 10, q: 'Único' })
  await expect(pagination.getByRole('button', { name: 'Siguiente' })).toHaveCount(0)
})
