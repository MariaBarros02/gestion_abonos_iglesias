import { expect, test } from '@playwright/test'

test('Abonos: registra y corrige con formato visual COP manteniendo la entrada editable', async ({ page }) => {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 18, nombre: 'Pastoral de prueba', rol: 'pastoral' }),
  }))
  await page.route('**/api/v1/admin/abonos/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({
      recaudos: [{ id: 2, nombre: 'Recaudo prueba', modalidad: 'fijo' }],
      participantes: [{ id: 3, recaudo_id: 2, nombre: 'Integrante prueba', pendiente: '50000.00',
        documento: 'TEST-03', excedente: '0' }],
      integrantes: [{ id: 4, nombre: 'Integrante prueba', documento: 'TEST-04' }],
      medios: [{ id: 5, nombre: 'Efectivo' }],
      moneda: 'COP', zona: 'America/Bogota',
    }),
  }))
  await page.route('**/api/v1/admin/abonos/movimientos?*', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ total: 1, items: [{
      id: 30, participante_id: 3, beneficiario: 'Integrante prueba', recaudo: 'Recaudo prueba con un nombre extremadamente largo que debe mostrarse completo y ocupar varias líneas sin quedar truncado',
      monto: '120000.00', moneda: 'COP', tipo: 'abono', recepcion_original: '2026-12-20T13:00:00Z',
    }] }),
  }))
  await page.goto('/admin/abonos?lang=es')
  await expect(page.getByText('Movimientos registrados', { exact: true })).toHaveCount(0)
  await expect(page.locator('.payments-result-count')).toHaveCount(0)
  const fundCell = page.locator('.payments-movements-table tbody tr:first-child td:nth-child(3)')
  await expect(fundCell).toContainText('mostrarse completo')
  await expect(fundCell).toHaveCSS('white-space', 'normal')
  await expect(fundCell).toHaveCSS('overflow-wrap', 'anywhere')
  await page.getByRole('button', { name: 'Gestionar abonos' }).click()
  const dialog = page.locator('.payments-dialog')
  const amount = dialog.locator('.money-control input')
  await expect(amount).toHaveCount(1)
  await amount.fill('1500000')
  await amount.blur()
  await expect(amount).toHaveValue('1.500.000,00')
  await amount.fill('12.500,50')
  await amount.blur()
  await expect(amount).toHaveValue('12.500,50')
  await dialog.getByRole('button', { name: 'Corregir' }).click()
  const corrected = dialog.locator('.money-control input')
  await expect(corrected).toHaveCount(1)
  await corrected.fill('125000')
  await corrected.blur()
  await expect(corrected).toHaveValue('125.000,00')
  await corrected.fill('')
  await expect(corrected).toHaveValue('')
  await dialog.getByRole('button', { name: 'Cerrar gestión de abonos' }).click()
  await expect(dialog).toBeHidden()
})
