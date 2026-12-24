import { expect, test } from '@playwright/test'

const member = (index) => ({
  id: index + 1, nombres: 'Integrante', apellidos: 'Prueba',
  documento: 'DOC-' + index, edad: 30, ministerios: [], estado: 'activo',
  telefono: '', tipo_documento_id: 1,
})
const auditEntry = (index) => ({
  id: index + 1, fecha: '2026-12-23T16:29:00-05:00',
  actor_id: 1, actor_nombre: 'Persona de prueba', rol: 'pastoral',
  accion: 'registrar_integrante', origen: 'web', resultado: 'exito',
  entidad: 'entidad_secreta_prueba', entidad_id: String(index),
  modulo: 'integrantes', correlacion: '11111111-1111-4111-8111-111111111111',
  motivo: '', antes: null, despues: null,
})
async function session(page, rol = 'pastoral') {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 4, nombre: 'Persona de prueba', rol }),
  }))
}
async function members(page) {
  await page.route('**/api/v1/admin/integrantes/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json', body: JSON.stringify([]),
  }))
  await page.route('**/api/v1/admin/menores/politicas', route => route.fulfill({
    status: 200, contentType: 'application/json', body: JSON.stringify([{ id: 1, version: 'v1' }]),
  }))
  await page.route(/\/api\/v1\/admin\/integrantes\?/, route => {
    const url = new URL(route.request().url())
    const offset = Number(url.searchParams.get('offset') || 0)
    return route.fulfill({ status: 200, contentType: 'application/json',
      body: JSON.stringify({ items: Array.from({ length: 10 }, (_, i) => member(offset + i)),
        total: 148, siguiente_offset: offset + 10 }),
    })
  })
}

test('Auditoría: detalles sin entidad, fecha compacta, acción capitalizada y páginas reales', async ({ page }) => {
  await session(page)
  await page.route('**/api/v1/admin/auditoria/acciones', route => route.fulfill({
    status: 200, contentType: 'application/json', body: '["registrar_integrante"]',
  }))
  await page.route(/\/api\/v1\/admin\/auditoria\?/, route => {
    const offset = Number(new URL(route.request().url()).searchParams.get('offset') || 0)
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({
      items: Array.from({ length: 10 }, (_, i) => auditEntry(offset + i)), total: 148,
      siguiente_offset: offset + 10,
    }) })
  })
  await page.goto('/admin/pastoral/auditoria')
  const table = page.locator('.data-table')
  await expect(table.locator('tbody tr')).toHaveCount(10)
  await expect(table.locator('.audit-date-column').first()).toBeVisible()
  await expect(table.locator('tbody .audit-date').first().locator('strong')).toContainText('23')
  await expect(table.locator('tbody tr').first()).toContainText('Registrar integrante')
  await table.locator('tbody details').first().locator('summary').click()
  const details = table.locator('tbody details').first()
  await expect(details).toContainText('integrantes')
  await expect(details).toContainText('11111111-1111-4111-8111-111111111111')
  await expect(details).not.toContainText('entidad_secreta_prueba')
  await expect(page.locator('.data-table-pagination')).toContainText('Mostrando 1–10 de 148 registros')
  await expect(page.locator('.data-table-pagination')).toContainText('15')
  await page.getByRole('button', { name: 'Página 2' }).click()
  await expect(page.locator('.data-table-pagination')).toContainText('Mostrando 11–20 de 148 registros')
  await expect(page.getByRole('button', { name: 'Página 2' })).toHaveAttribute('aria-current', 'page')
})

test('Integrantes: botón junto a alta, modal de columnas y descarga real', async ({ page }) => {
  await session(page)
  await members(page)
  let exportQuery = null
  await page.route('**/api/v1/admin/integrantes/exportacion?*', route => {
    exportQuery = new URL(route.request().url()).searchParams
    return route.fulfill({ status: 200, headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': 'attachment; filename="integrantes.xlsx"',
    }, body: Buffer.from('PK') })
  })
  await page.goto('/admin/integrantes')
  const actions = page.locator('.member-heading-actions')
  await expect(actions.getByRole('button', { name: /Registrar integrante adulto/ })).toBeVisible()
  await actions.getByRole('button', { name: /Exportar integrantes/ }).click()
  const dialog = page.getByRole('dialog', { name: /Exportar integrantes/ })
  await expect(dialog).toBeVisible()
  await expect(dialog.locator('input[type=checkbox]')).toHaveCount(12)
  await dialog.getByRole('button', { name: /Quitar todas/ }).click().catch(async () => {
    await dialog.getByRole('button', { name: /Clear/ }).click()
  })
  await expect(dialog.getByRole('button', { name: /Descargar Excel/ })).toBeDisabled()
  await dialog.locator('input[type=checkbox]').first().check()
  const download = page.waitForEvent('download')
  await dialog.getByRole('button', { name: /Descargar Excel/ }).click()
  const file = await download
  expect(file.suggestedFilename()).toBe('integrantes.xlsx')
  expect(exportQuery.get('columnas')).toBe('documento')
  await expect(dialog).toBeHidden()
  await expect(page.locator('.data-table-pagination')).toContainText('148 registros')
})

test('Navegación: restablece el desplazamiento al cambiar de ruta, sin afectar paginación', async ({ page }) => {
  await session(page)
  await members(page)
  await page.route('**/api/v1/admin/auditoria/acciones', route => route.fulfill({
    status: 200, contentType: 'application/json', body: '[]',
  }))
  await page.route(/\/api\/v1\/admin\/auditoria\?/, route => route.fulfill({
    status: 200, contentType: 'application/json', body: JSON.stringify({
      items: [], total: 0, siguiente_offset: null,
    }),
  }))
  await page.goto('/admin/integrantes')
  await page.evaluate(() => {
    document.body.style.minHeight = '3400px'
    window.scrollTo(0, 900)
  })
  await expect.poll(() => page.evaluate(() => window.scrollY)).toBeGreaterThan(500)
  await page.evaluate(() => {
    history.pushState(null, '', '/admin/pastoral/auditoria')
    window.dispatchEvent(new PopStateEvent('popstate'))
  })
  await expect.poll(() => page.evaluate(() => window.scrollY)).toBeLessThanOrEqual(16)
  await expect(page.locator('#contenido')).toBeFocused()
  await expect(page.locator('.audit-filter-card')).toBeVisible()
})

test('Configuración institucional: secciones visuales y controles conservados', async ({ page }) => {
  await session(page)
  await page.route('**/api/v1/public/iglesia', route => route.fulfill({
    status: 200, contentType: 'application/json', body: JSON.stringify({
      nombre: 'Institución de prueba', direccion: 'Calle ficticia',
      correo: 'contacto@example.test', telefono: '3000000000',
      horarios: ['Domingo 9:00'], color_principal: '#143B47', color_secundario: '#08776D',
      logo_url: null, moneda: 'COP', zona_horaria: 'America/Bogota', locale: 'es-CO',
    }),
  }))
  await page.route('**/api/v1/admin/catalogos/**', route => route.fulfill({
    status: 200, contentType: 'application/json', body: '[]',
  }))
  await page.goto('/admin/pastoral/institucion')
  await expect(page.locator('.institution-settings-hero')).toBeVisible()
  for (const title of ['Información general', 'Horarios de atención', 'Colores institucionales']) {
    await expect(page.getByRole('heading', { name: title })).toBeVisible()
  }
  await expect(page.locator('input[autocomplete=organization]')).toHaveValue('Institución de prueba')
  await expect(page.locator('.institution-settings-colors input[type=color]')).toHaveCount(2)
  await expect(page.locator('.institution-settings-logo-form input[type=file]')).toHaveCount(1)
  await expect(page.locator('.institution-settings-form form')).toHaveCount(3)
  await expect(page.locator('.institution-theme-card')).toHaveCount(5)
  await expect(page.getByRole('button', { name: 'Guardar información institucional' })).toBeDisabled()
  await page.locator('input[autocomplete=organization]').fill('Institución editada para prueba')
  await expect(page.getByRole('button', { name: 'Guardar información institucional' })).toBeEnabled()
  await page.getByRole('button', { name: /Violeta espiritual/ }).click()
  await expect(page.locator('#institution-primary-color')).toHaveValue('#63458A')
  await expect(page.getByRole('button', { name: 'Guardar colores' })).toBeEnabled()
  await page.locator('#institution-primary-color').fill('#1E3A5F')
  await expect(page.getByText('Personalizado', { exact: true })).toBeVisible()
})

test('Códigos: panel responsivo y estados sin alterar funcionalidades', async ({ page }) => {
  await session(page)
  await page.route('**/api/v1/admin/codigos/eventos', route => route.fulfill({
    status: 200, contentType: 'application/json', body: '[]',
  }))
  await page.route(/\/api\/v1\/admin\/codigos\?/, route => route.fulfill({
    status: 200, contentType: 'application/json', body: JSON.stringify({
      items: [
        { id: 1, evento: 'Evento ficticio', inicio: '2020-01-01T00:00:00Z',
          fin: '2030-01-01T00:00:00Z', usos: 3, limite: 10, revocado: null, codigo: '12345678' },
        { id: 2, evento: null, inicio: '2020-01-01T00:00:00Z',
          fin: '2021-01-01T00:00:00Z', usos: 0, limite: null,
          revocado: '2020-10-01T00:00:00Z', codigo: null },
      ], siguiente_offset: null,
    }),
  }))
  await page.goto('/admin/pastoral/codigos')
  await expect(page.locator('.codes-hero')).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Crear código' })).toBeVisible()
  await expect(page.locator('.codes-card')).toHaveCount(2)
  await expect(page.locator('.codes-card-info strong').first()).not.toContainText(/enero|January|miércoles|Wednesday/)
  await expect(page.locator('.codes-card-info strong').first()).toContainText(/\d{1,2}\/\d{1,2}\/\d{4}/)
  await expect(page.locator('.codes-status--activo')).toHaveCount(1)
  await expect(page.locator('.codes-status--revocado')).toHaveCount(1)
  await page.locator('.codes-card').first().getByRole('button', { name: /Ver código/ }).click()
  await expect(page.locator('.codes-preview .code-value').first()).toContainText('12345678')
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(1)
})
