import { expect, test } from '@playwright/test'

test('Integrantes: sólo nombre y ministerios admiten saltos y el selector es múltiple', async ({ page }) => {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 18, nombre: 'Pastoral de prueba', rol: 'pastoral' }),
  }))
  await page.route('**/api/v1/admin/integrantes/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify([
      { id: 1, nombre: 'Cédula', tipo: 'documento', activo: true },
      { id: 11, nombre: 'Ministerio de enseñanza y acompañamiento familiar', tipo: 'ministerio', activo: true },
      { id: 12, nombre: 'Ministerio de música y oración comunitaria', tipo: 'ministerio', activo: true },
    ]),
  }))
  await page.route('**/api/v1/admin/menores/politicas', route => route.fulfill({
    status: 200, contentType: 'application/json', body: '[{"id":5,"version":"2026"}]',
  }))
  const filterRequests = []
  await page.route(/\/api\/v1\/admin\/integrantes\?/, route => {
    filterRequests.push(new URL(route.request().url()).searchParams)
    return route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ total: 1, siguiente_offset: null, items: [{
      id: 3, nombres: 'Nombre compuesto extraordinariamente extenso',
      apellidos: 'Apellidos también extensos de prueba',
      documento: 'DOCUMENTO-EXTENSO-00123456789', edad: 32,
      telefono: '+57 300 123 4567', correo: 'integrante.muy.largo@example.test',
      ministerios: ['Ministerio de enseñanza y acompañamiento familiar', 'Ministerio de música y oración comunitaria'],
      ministerio_ids: [11,12], estado: 'activo', tipo_documento_id: 1,
      nacimiento: '1994-02-10', genero: 'NR',
    }] }),
    })
  })
  await page.goto('/admin/integrantes?lang=es')
  const table = page.locator('.member-table-panel .data-table')
  await expect(table.locator('tbody tr')).toHaveCount(1)
  const wrapping = await table.locator('tbody tr').first().locator('td').evaluateAll(cells =>
    cells.map(cell => getComputedStyle(cell).whiteSpace))
  expect(wrapping[0]).not.toBe('nowrap')
  expect(wrapping[4]).not.toBe('nowrap')
  for (const i of [1,2,3,5,6]) expect(wrapping[i]).toBe('nowrap')
  const filterForm = page.locator('.member-filter-card')
  const filterLayout = filterForm.locator('.member-filter-layout')
  const filterGeometry = await filterLayout.evaluate(layout => {
    const labels = [...layout.querySelectorAll('.member-filters label')]
    const controls = [...layout.querySelectorAll('.member-filters input, .member-filters select, .member-filter-actions .button')]
    const bounds = layout.getBoundingClientRect()
    return {
      available: bounds.width,
      tops: labels.map(label => Math.round(label.getBoundingClientRect().top)),
      heights: controls.map(control => Math.round(control.getBoundingClientRect().height)),
      overflow: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
    }
  })
  expect(filterGeometry.overflow).toBe(false)
  expect(filterGeometry.heights.every(height => height === 42)).toBe(true)
  if (filterGeometry.available >= 1100) {
    expect(new Set(filterGeometry.tops).size).toBe(1)
  }
  await filterForm.locator('input[type="search"]').fill('María')
  await filterForm.locator('.member-filters select').nth(0).selectOption('2')
  await filterForm.locator('.member-filters select').nth(2).selectOption('activo')
  await filterForm.getByRole('button', { name: /Buscar/i }).click()
  await expect.poll(() => filterRequests.at(-1)?.get('q')).toBe('María')
  expect(filterRequests.at(-1)?.get('mes')).toBe('2')
  expect(filterRequests.at(-1)?.get('estado')).toBe('activo')
  expect(filterRequests.at(-1)?.get('offset')).toBe('0')
  await page.getByRole('button', { name: /Registrar integrante adulto/ }).click()
  const options = page.locator('.member-ministry-option')
  await expect(options).toHaveCount(2)
  await options.first().click()
  await options.nth(1).click()
  await expect(options.locator('input:checked')).toHaveCount(2)
  await expect(page.locator('.member-ministry-counter')).toContainText('2')
})
