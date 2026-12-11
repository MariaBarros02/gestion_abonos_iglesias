import { expect, test } from '@playwright/test'

test('abonos: modal de gestión accesible, navegación por operaciones y cierre con Escape', async ({ page }) => {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 11, rol: 'pastoral', nombre: 'Persona de prueba' }),
  }))
  await page.route('**/api/v1/admin/abonos/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({
      moneda: 'COP', zona: 'America/Bogota',
      recaudos: [{ id: 7, nombre: 'Retiro comunitario', modalidad: 'fijo' }],
      participantes: [{ id: 4, recaudo_id: 7, nombre: 'Integrante de prueba', documento: '1234', pendiente: 80000, excedente: 0 }],
      integrantes: [{ id: 1, nombre: 'Integrante de prueba', documento: '1234' }],
      medios: [{ id: 3, nombre: 'Transferencia' }],
    }),
  }))
  await page.route('**/api/v1/admin/abonos/movimientos?**', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify([{
      id: 42, beneficiario: 'Integrante de prueba', recaudo: 'Retiro comunitario',
      monto: '30000', moneda: 'COP', tipo: 'abono', fecha_recepcion: '2026-12-01',
      precision_recepcion: 'EXACT', participante_id: 4,
    }]),
  }))
  await page.goto('/admin/abonos')
  const trigger = page.getByRole('button', { name: /Gestionar abonos/i })
  await expect(trigger).toBeVisible()
  await expect(page.getByText('Gestión financiera / RF-041 a RF-047')).toHaveCount(0)
  await expect(page.getByRole('dialog')).toHaveCount(0)
  await trigger.click()
  const dialog = page.getByRole('dialog', { name: 'Gestionar abonos' })
  await expect(dialog).toBeVisible()
  await expect(dialog.getByText('Operación', { exact: true })).toHaveCount(0)
  await expect(dialog.getByRole('button', { name: 'Registrar abono' })).toHaveAttribute('aria-pressed', 'true')
  await expect(dialog.getByLabel('Recaudo', { exact: true })).toBeVisible()
  await dialog.getByRole('button', { name: 'Trasladar', exact: true }).click()
  await expect(dialog.getByText('Compromiso destino')).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(dialog).toHaveCount(0)
  await expect(trigger).toBeFocused()
  await page.getByRole('button', { name: 'Gestionar', exact: true }).click()
  await expect(dialog).toBeVisible()
  await expect(dialog.getByRole('button', { name: 'Devolver' })).toHaveAttribute('aria-pressed', 'true')
  await dialog.getByRole('button', { name: 'Cerrar gestión de abonos' }).click()
  await expect(dialog).toHaveCount(0)
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(1)
})
