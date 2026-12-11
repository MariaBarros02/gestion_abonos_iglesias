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
  test.setTimeout(45000)
  const trigger = page.getByRole('button', { name: /Gestionar abonos/i })
  await expect(trigger).toBeVisible()
  await expect(page.getByText('Gestión financiera / RF-041 a RF-047')).toHaveCount(0)
  await expect(page.getByRole('dialog')).toHaveCount(0)
  await test.step('abrir modal principal', async () => { await trigger.click({ timeout: 7000 }) })
  const dialog = page.getByRole('dialog', { name: 'Gestionar abonos' })
  await expect(dialog).toBeVisible()
  await expect(dialog.getByText('Operación', { exact: true })).toHaveCount(0)
  await expect(dialog.getByRole('button', { name: 'Registrar abono' })).toHaveAttribute('aria-pressed', 'true')
  await expect(dialog.getByLabel('Recaudo', { exact: true })).toBeVisible()
  await test.step('seleccionar traslado', async () => { await dialog.getByRole('button', { name: 'Trasladar', exact: true }).click({ timeout: 7000 }) })
  await expect(dialog.getByText('Compromiso destino')).toBeVisible()
  await dialog.locator('select').first().selectOption('42')
  await expect(dialog.locator('.payments-selected-amount')).toContainText('30.000,00')
  await expect(dialog.locator('input[placeholder="80.000,00"]')).toHaveCount(0)
  await test.step('cerrar con Escape', async () => { await page.keyboard.press('Escape') })
  await expect(dialog).toHaveCount(0)
  await expect(trigger).toBeFocused()
  await test.step('abrir desde movimiento del historial', async () => {
    const action = page.getByRole('button', { name: 'Gestionar', exact: true })
    await action.evaluate(element => element.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' }))
    if (test.info().project.name === 'mobile') {
      // Además de la apertura táctil principal, verifica el acceso por teclado en tarjetas móviles.
      await action.focus()
      await page.keyboard.press('Enter')
    } else {
      await action.click({ timeout: 7000 })
    }
  })
  await expect(dialog).toBeVisible()
  await expect(dialog.getByRole('button', { name: 'Devolver' })).toHaveAttribute('aria-pressed', 'true')
  await test.step('cerrar desde botón', async () => {
    const close = dialog.getByRole('button', { name: 'Cerrar gestión de abonos' })
    if (test.info().project.name === 'mobile') {
      await close.focus()
      await page.keyboard.press('Enter')
    } else {
      await close.click({ timeout: 7000 })
    }
  })
  await expect(dialog).toHaveCount(0)
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(1)
})
