import { expect, test } from '@playwright/test'

test('Importaciones: avisos globales visibles durante scroll, sin tarjetas duplicadas ni alertas internas', async ({ page }) => {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 18, rol: 'operador', nombre: 'Operador de prueba' }),
  }))
  await page.route('**/api/v1/admin/importaciones/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({
      documentos: [], medios: [], recaudos: [], ministerios: [], zona: 'America/Bogota',
    }),
  }))
  let fail = false
  await page.route('**/api/v1/admin/importaciones/integrantes/vista-previa', route =>
    route.fulfill(fail
      ? { status: 422, contentType: 'application/json', body: '{"detail":"Archivo Excel inválido"}' }
      : { status: 200, contentType: 'application/json', body: JSON.stringify({
          id: 11, tipo: 'integrantes', errores: 1, advertencias: 0,
          filas: [{ numero: 2, datos: { nombres: 'Prueba', apellidos: 'Ejemplo', documento: '0001' },
            errores: ['Documento repetido dentro del archivo'], advertencias: [] }],
        }) }),
  ))
  await page.goto('/admin/importaciones?lang=es')
  await expect(page.locator('.imports-steps')).toHaveCount(0)
  await expect(page.locator('.imports-card')).toHaveCount(2)
  await expect(page.getByRole('heading', { name: /Descarga la plantilla/ })).toBeVisible()
  await expect(page.getByRole('heading', { name: /Carga y valida el archivo/ })).toBeVisible()
  await page.locator('input[type=file]').setInputFiles({
    name: 'prueba.xlsx',
    mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    buffer: Buffer.from('archivo simulado'),
  })
  const validate = page.getByRole('button', { name: 'Validar y previsualizar' })
  await validate.click()
  const toast = page.locator('#notice-layer .action-notice')
  await expect(toast).toBeVisible()
  await expect(toast).toContainText('El archivo contiene errores')
  await expect(toast).toHaveClass(/action-notice--error/)
  await expect(page.locator('.imports-content .action-notice')).toHaveCount(0)
  await expect(page.locator('.imports-notice')).toHaveCount(0)
  await expect(page.getByText('Documento repetido dentro del archivo')).toBeVisible()
  const before = await page.locator('.imports-content').boundingBox()
  await page.evaluate(() => { document.body.style.minHeight = '250vh'; window.scrollTo(0, document.body.scrollHeight) })
  await expect(toast).toBeVisible()
  expect((await toast.boundingBox()).y).toBeLessThan(120)
  // La notificación es un Teleport a la capa fija y no ocupa espacio del panel.
  expect((await page.locator('.imports-content').boundingBox()).height).toBe(before.height)
  await expect(toast).toHaveCount(1)
  await toast.getByRole('button', { name: 'Cerrar mensaje' }).click()
  await expect(toast).toHaveCount(0)
  await expect(page.getByText('Documento repetido dentro del archivo')).toBeVisible()

  fail = true
  await validate.click()
  await expect(toast).toContainText('Archivo Excel inválido')
  await expect(toast).toHaveClass(/action-notice--error/)
  await expect(toast).toHaveCount(1)
  await expect(page.getByText('Documento repetido dentro del archivo')).toHaveCount(0)
})
