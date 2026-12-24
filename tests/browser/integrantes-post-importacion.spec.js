import { expect, test } from '@playwright/test'

async function session(page) {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 4, nombre: 'Pastoral de prueba', rol: 'pastoral' }),
  }))
}

const imported = {
  id: 85, tipo_documento_id: 1, tipo_documento: 'Cédula',
  documento: '0000085', nombres: 'María', apellidos: 'Importada',
  nacimiento: '1990-02-01', edad: 36, genero: 'NR', telefono: null,
  correo: null, ingreso: null, registrado: '2026-12-24T12:00:00Z',
  ministerio_ids: [2], ministerios: ['Música'], estado: 'activo',
}
const manual = { ...imported, id: 84, documento: '0000084', nombres: 'Persona',
  apellidos: 'Manual', telefono: '3000000000', correo: 'manual@example.test' }

test('Integrantes: muestra registros manuales e importados con campos opcionales vacíos', async ({ page }) => {
  await session(page)
  await page.route('**/api/v1/admin/integrantes/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json', body: JSON.stringify([
      { id: 1, nombre: 'Cédula', tipo: 'documento', activo: true },
      { id: 2, nombre: 'Música', tipo: 'ministerio', activo: true },
    ]),
  }))
  await page.route('**/api/v1/admin/menores/politicas', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: '[{"id":7,"version":"vigente","publicada":"2026-01-01T00:00:00Z"}]',
  }))
  await page.route(/\/api\/v1\/admin\/integrantes\?/, route => {
    const search = new URL(route.request().url()).searchParams.get('q')
    const items = search ? [imported] : [manual, imported]
    return route.fulfill({ status: 200, contentType: 'application/json',
      body: JSON.stringify({ items, total: items.length, siguiente_offset: null }),
    })
  })
  await page.goto('/admin/integrantes?lang=es')
  await expect(page.locator('.member-table-panel tbody tr')).toHaveCount(2)
  await expect(page.locator('.member-table-panel')).toContainText('Importada')
  await expect(page.locator('.member-table-panel')).toContainText('Manual')
  await expect(page.getByText(/Para registrar integrantes, Pastoral debe publicar/)).toHaveCount(0)
  await page.getByRole('button', { name: /Registrar integrante adulto/ }).click()
  await expect(page.getByRole('dialog')).toBeVisible()
  await page.getByRole('button', { name: 'Cancelar' }).first().click()
  await page.locator('.member-filters input[type=search]').fill('Importada')
  await page.getByRole('button', { name: 'Buscar' }).click()
  await expect(page.locator('.member-table-panel tbody tr')).toHaveCount(1)
  await expect(page.locator('.member-table-panel')).toContainText('0000085')
})

test('Integrantes: falla el listado pero no se afirma que falte la política vigente', async ({ page }) => {
  await session(page)
  await page.route('**/api/v1/admin/integrantes/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json', body: '[]',
  }))
  await page.route('**/api/v1/admin/menores/politicas', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: '[{"id":7,"version":"vigente","publicada":"2026-01-01T00:00:00Z"}]',
  }))
  await page.route(/\/api\/v1\/admin\/integrantes\?/, route => route.fulfill({
    status: 500, contentType: 'application/json', body: '{"detail":"Error interno"}',
  }))
  await page.goto('/admin/integrantes?lang=es')
  await expect(page.getByText('No se pudo consultar el listado de integrantes. Intenta nuevamente.')).toBeVisible()
  await expect(page.getByText(/Para registrar integrantes, Pastoral debe publicar/)).toHaveCount(0)
})

test('Integrantes: error de política no se interpreta como política inexistente', async ({ page }) => {
  await session(page)
  await page.route('**/api/v1/admin/integrantes/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json', body: '[]',
  }))
  await page.route('**/api/v1/admin/menores/politicas', route => route.fulfill({
    status: 503, contentType: 'application/json', body: '{"detail":"Servicio no disponible"}',
  }))
  await page.route(/\/api\/v1\/admin\/integrantes\?/, route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ items: [imported], total: 1, siguiente_offset: null }),
  }))
  await page.goto('/admin/integrantes?lang=es')
  await expect(page.locator('.member-table-panel')).toContainText('Importada')
  await expect(page.getByText('No se pudo consultar la política de privacidad. Intenta nuevamente.')).toBeVisible()
  await expect(page.getByText(/Para registrar integrantes, Pastoral debe publicar/)).toHaveCount(0)
})
