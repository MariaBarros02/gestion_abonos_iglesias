import { expect, test } from '@playwright/test'

test('abonos: buscador único por columnas, limpieza y paginación en escritorio y móvil', async ({ page }) => {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 11, rol: 'pastoral', nombre: 'Pastoral de prueba' }),
  }))
  await page.route('**/api/v1/admin/abonos/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ moneda: 'COP', zona: 'America/Bogota',
      recaudos: [], participantes: [], integrantes: [], medios: [] }),
  }))
  const movements = [
    { id: 300, beneficiario: 'María José Muñoz', recaudo: 'Retiro de mujeres', recaudo_descripcion: 'Actividad espiritual',
      monto: '80000', tipo: 'abono', fecha_recepcion: '2020-01-05' },
    { id: 299, beneficiario: 'Ana Pérez', recaudo: 'Retiro de adultos', recaudo_descripcion: 'Encuentro familiar',
      monto: '10000', tipo: 'devolucion', fecha_recepcion: '2020-01-06' },
    ...Array.from({ length: 123 }, (_, index) => ({
      id: 298 - index, beneficiario: 'Persona de prueba', recaudo: 'Recaudo ordinario',
      recaudo_descripcion: 'General', monto: '5000', tipo: 'abono', fecha_recepcion: '2020-02-20',
    })),
  ].map(item => ({ ...item, moneda: 'COP',
    registrado: '2026-12-01T12:30:00-05:00', precision_recepcion: 'EXACT', participante_id: 4 }))
  const normalize = value => String(value || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
  let requests = 0
  const requestedOffsets = []
  await page.route('**/api/v1/admin/abonos/movimientos?**', route => {
    requests++
    const { searchParams } = new URL(route.request().url())
    const q = normalize(searchParams.get('q') || '').trim()
    const available = movements.filter(item => {
      const text = [item.beneficiario, item.recaudo, item.recaudo_descripcion,
        item.tipo, item.tipo === 'devolucion' ? 'devolución' : '',
        item.fecha_recepcion, '05/01/2020', '01/12/2026',
        item.monto === '80000' ? '80.000,00' : '5.000,00'].map(normalize).join(' ')
      return !q || text.includes(q)
    })
    const offset = Number(searchParams.get('offset') || 0)
    requestedOffsets.push(offset)
    const limit = Number(searchParams.get('limite') || 100)
    return route.fulfill({ status: 200, contentType: 'application/json',
      body: JSON.stringify({ total: available.length, items: available.slice(offset, offset + limit) }) })
  })
  await page.goto('/admin/abonos')
  const search = page.getByRole('searchbox', { name: /Buscar movimientos/ })
  await expect(search).toBeVisible()
  await expect(page.getByRole('navigation', { name: 'Páginas de movimientos' })).toContainText('de 125')
  const area = page.locator('.payments-history ' +
    (test.info().project.name === 'mobile' ? '.payments-mobile-cards' : '.payments-table-wrap'))
  await search.fill('maria jose')
  await expect(page.getByRole('navigation', { name: 'Páginas de movimientos' })).toContainText('de 1')
  await expect(area.getByText('María José Muñoz')).toBeVisible()

  await search.fill('espiritual')
  await expect(page.getByRole('navigation', { name: 'Páginas de movimientos' })).toContainText('de 1')
  await search.fill('80.000,00')
  await expect(page.getByRole('navigation', { name: 'Páginas de movimientos' })).toContainText('de 1')
  await search.fill('DEVOLUCION')
  await expect(page.getByRole('navigation', { name: 'Páginas de movimientos' })).toContainText('de 1')
  await expect(area.locator('.payments-type--refund')).toBeVisible()

  await search.fill('2020-01-06')
  await expect(page.getByRole('navigation', { name: 'Páginas de movimientos' })).toContainText('de 1')
  await search.fill('no existe ese movimiento')
  await expect(page.getByRole('navigation', { name: 'Páginas de movimientos' })).toContainText('de 0')
  await expect(area.getByText('No se encontraron movimientos que coincidan con la búsqueda')).toBeVisible()

  await page.getByRole('button', { name: 'Limpiar búsqueda' }).click()
  await expect(search).toHaveValue('')
  await expect(page.getByRole('navigation', { name: 'Páginas de movimientos' })).toContainText('de 125')
  const pagination = page.getByRole('navigation', { name: 'Páginas de movimientos' })
  await expect(pagination).toContainText('Mostrando 1–10 de 125')
  // Cada página contiene como máximo 1de 0, no 100.
  await expect(area.locator(test.info().project.name === 'mobile' ? '.payments-mobile-card' : 'tbody tr')).toHaveCount(10)
  for (let nextPage = 1; nextPage <= 12; nextPage++) {
    await pagination.getByRole('button', { name: 'Siguiente' }).click()
    await expect(pagination.getByRole('button', { name: `Página ${nextPage + 1}` })).toHaveAttribute('aria-current', 'page')
    expect(requestedOffsets).toContain(nextPage * 10)
  }
  await expect(pagination).toContainText('Mostrando 121–125 de 125')
  await expect(pagination.getByRole('button', { name: 'Siguiente' })).toBeDisabled()
  // Un movimiento fuera de la primera página mantiene su acción de gestión.
  const manage = area.getByRole('button', { name: 'Gestionar', exact: true }).first()
  await expect(manage).toBeVisible()
  await manage.focus()
  await page.keyboard.press('Enter')
  await expect(page.getByRole('dialog', { name: 'Gestionar abonos' })).toBeVisible()
  await page.keyboard.press('Escape')
  await search.fill('maria')
  await expect(page.getByRole('navigation', { name: 'Páginas de movimientos' })).toContainText('de 1')
  // Se conserva el resumen de registros aun cuando solo existe una página.
  await expect(pagination).toContainText('Mostrando 1–1 de 1')
  await expect(pagination.getByRole('button', { name: 'Siguiente' })).toHaveCount(0)
  expect(requests).toBeLessThan(30)
})
