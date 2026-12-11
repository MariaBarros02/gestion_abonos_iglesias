import { expect, test } from '@playwright/test'

test('abonos: colores de movimientos y botones de gestión accesibles', async ({ page }) => {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 11, rol: 'pastoral', nombre: 'Pastoral de prueba' }),
  }))
  await page.route('**/api/v1/admin/abonos/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({
      moneda: 'COP', zona: 'America/Bogota', recaudos: [],
      participantes: [], integrantes: [], medios: [{ id: 3, nombre: 'Transferencia' }],
    }),
  }))
  const entries = [
    { id: 10, tipo: 'abono', monto: '20000', reemplaza_id: null },
    { id: 11, tipo: 'anulacion', monto: '20000' },
    { id: 12, tipo: 'devolucion', monto: '10000' },
    { id: 13, tipo: 'traslado_salida', monto: '5000' },
    { id: 14, tipo: 'traslado_entrada', monto: '5000' },
    { id: 15, tipo: 'abono', monto: '30000', reemplaza_id: 10 },
  ].map(item => ({
    ...item, beneficiario: 'Integrante de prueba', recaudo: 'Retiro de prueba',
    moneda: 'COP', fecha_recepcion: '2026-12-01', precision_recepcion: 'EXACT', participante_id: 4,
  }))
  await page.route('**/api/v1/admin/abonos/movimientos?**', route => route.fulfill({
    status: 200, contentType: 'application/json', body: JSON.stringify(entries),
  }))
  await page.goto('/admin/abonos')
  const layout = test.info().project.name === 'mobile' ? '.payments-mobile-cards' : '.payments-table-wrap'
  const area = page.locator('.payments-history ' + layout)
  await expect(area.locator('.payments-type--income')).toContainText('Abono')
  await expect(area.locator('.payments-type--void')).toContainText('Anulación')
  await expect(area.locator('.payments-type--refund')).toContainText('Devolución')
  await expect(area.locator('.payments-type--transfer')).toHaveCount(2)
  await expect(area.locator('.payments-type--adjustment')).toContainText('Abono corregido')
  const action = area.getByRole('button', { name: 'Gestionar', exact: true }).first()
  await expect(action).toBeVisible()
  await expect(action).toHaveClass(/button-primary/)
  await action.focus()
  await page.keyboard.press('Enter')
  await expect(page.getByRole('dialog', { name: 'Gestionar abonos' })).toBeVisible()
})
