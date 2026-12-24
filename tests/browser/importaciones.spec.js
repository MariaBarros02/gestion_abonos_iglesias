import { expect, test } from '@playwright/test'

test('RF-050/RF-051: descargar plantilla, previsualizar, revisar advertencias y confirmar', async ({ page }) => {
  let uploaded = null
  let accepted = null
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 18, rol: 'operador', nombre: 'Operador de prueba' }),
  }))
  await page.route('**/api/v1/admin/importaciones/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({
      documentos: [{ id: 1, nombre: 'Documento de prueba' }],
      medios: [{ id: 2, nombre: 'Medio de prueba' }],
      recaudos: [{ id: 3, nombre: 'Recaudo prueba' }],
      ministerios: [], politica: { id: 4, version: '2026' }, zona: 'America/Bogota',
      moneda: 'COP',
    }),
  }))
  await page.route('**/api/v1/admin/importaciones/plantilla/**', route => route.fulfill({
    status: 200,
    headers: { 'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' },
    body: 'Archivo simulado en el navegador, generado por el backend real en integración.',
  }))
  await page.route('**/api/v1/admin/importaciones/**/vista-previa', route => {
    uploaded = JSON.parse(route.request().postData())
    const tipo = route.request().url().includes('integrantes') ? 'integrantes' : 'abonos'
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({
      id: tipo === 'integrantes' ? 10 : 20, tipo, errores: 0,
      advertencias: tipo === 'integrantes' ? 0 : 1,
      filas: [{
        numero: 2, datos: tipo === 'integrantes'
          ? { nombres: 'Nombre', apellidos: 'Prueba', documento: 'DOC-TEST' }
          : { documento: 'DOC-TEST', recaudo_id: 3, monto: '150.00' },
        errores: [], advertencias: tipo === 'integrantes'
          ? [] : ['Coincidencia de integrante, fecha e importe con otro abono'],
      }],
    }) })
  })
  await page.route('**/api/v1/admin/importaciones/lotes/*/confirmar', route => {
    accepted = JSON.parse(route.request().postData())
    return route.fulfill({ status: 200, contentType: 'application/json',
      body: JSON.stringify({ id: 10, filas: 1, estado: 'confirmado' }) })
  })

  await page.goto('/admin/importaciones')
  await expect(page.getByRole('heading', { name: 'Importaciones' })).toBeVisible()
  await expect(page.locator('.imports-panel')).not.toContainText(/RF-050|RF-051|HU-050|HU-051/)
  const importLink = page.getByRole('navigation').getByRole('link', { name: /Importaciones/ }).first()
  await expect(importLink).toHaveAttribute('aria-current', 'page')
  const members = page.getByRole('tab', { name: /Integrantes/ })
  const payments = page.getByRole('tab', { name: /Abonos/ })
  await expect(members).toHaveAttribute('aria-selected', 'true')
  await members.focus()
  await page.keyboard.press('ArrowRight')
  await expect(payments).toBeFocused()
  await expect(payments).toHaveAttribute('aria-selected', 'true')
  await page.keyboard.press('ArrowLeft')
  await expect(members).toBeFocused()
  const downloadButton = page.getByRole('button', { name: /Descargar plantilla de integrantes/ })
  await expect(downloadButton).toBeVisible()
  await downloadButton.click()
  await expect(page.getByText(/Plantilla descargada/)).toBeVisible()

  const file = { name: 'plantilla.xlsx', mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    buffer: Buffer.from('archivo de prueba no persistido') }
  await page.locator('input[type=file]').setInputFiles(file)
  await page.getByRole('button', { name: 'Validar y previsualizar' }).click()
  await expect(page.getByText('Fila 2')).toBeVisible()
  expect(uploaded.nombre).toBe('plantilla.xlsx')
  expect(uploaded.archivo).toBeTruthy()
  await page.getByRole('button', { name: 'Confirmar importación' }).click()
  await expect(page.getByText(/Importación confirmada/)).toBeVisible()
  expect(accepted.advertencias_aceptadas).toEqual({})

  await payments.click()
  await expect(page.getByRole('button', { name: /Descargar plantilla de abonos/ })).toBeVisible()
  await page.locator('input[type=file]').setInputFiles(file)
  await page.getByRole('button', { name: 'Validar y previsualizar' }).click()
  const confirm = page.getByRole('button', { name: 'Confirmar importación' })
  await expect(confirm).toBeDisabled()
  await expect(page.getByText(/Coincidencia de integrante/)).toBeVisible()
  await page.getByRole('textbox', { name: /Justificación de revisión/ }).fill('Coincidencia revisada con comprobante físico')
  await expect(confirm).toBeEnabled()
  await confirm.click()
  await expect(page.getByText(/Importación confirmada/)).toBeVisible()
  expect(accepted.advertencias_aceptadas['2']).toContain('comprobante físico')
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(1)
})

test('RF-050: errores por fila bloquean confirmación y el archivo puede ser reemplazado', async ({ page }) => {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 18, rol: 'pastoral', nombre: 'Pastoral prueba' }),
  }))
  await page.route('**/api/v1/admin/importaciones/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json', body: JSON.stringify({
      documentos: [], medios: [], recaudos: [], ministerios: [], zona: 'America/Bogota',
    }),
  }))
  await page.route('**/api/v1/admin/importaciones/integrantes/vista-previa', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 30, errores: 1, advertencias: 0,
      filas: [{ numero: 2, datos: { nombres: 'Mal', apellidos: 'Documento', documento: '0001' },
        errores: ['Documento duplicado'], advertencias: [] }],
    }),
  }))
  await page.goto('/admin/importaciones')
  const file = { name: 'integrantes.xlsx', mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    buffer: Buffer.from('prueba local') }
  await page.locator('input[type=file]').setInputFiles(file)
  await page.getByRole('button', { name: 'Validar y previsualizar' }).click()
  await expect(page.getByText('Documento duplicado')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Confirmar importación' })).toBeDisabled()
})

test('Importaciones: recupera validación del mismo archivo después de un error de servicio', async ({ page }) => {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 18, rol: 'operador', nombre: 'Operador de prueba' }),
  }))
  await page.route('**/api/v1/admin/importaciones/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ documentos: [], medios: [], recaudos: [], ministerios: [], zona: 'America/Bogota' }),
  }))
  let attempts = 0
  await page.route('**/api/v1/admin/importaciones/integrantes/vista-previa', route => {
    attempts++
    return route.fulfill(attempts === 1
      ? { status: 503, contentType: 'application/json', body: '{"detail":"Servicio temporalmente no disponible"}' }
      : { status: 200, contentType: 'application/json',
          body: JSON.stringify({ id: 25, tipo: 'integrantes', errores: 0, advertencias: 0,
            filas: [{ numero: 2, datos: { nombres: 'Ana', apellidos: 'Prueba', documento: '123' }, errores: [], advertencias: [] }] }) })
  })
  await page.goto('/admin/importaciones?lang=es')
  const upload = { name: 'reintento.xlsx', mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    buffer: Buffer.from('archivo de prueba') }
  await page.locator('input[type=file]').setInputFiles(upload)
  await page.getByRole('button', { name: 'Validar y previsualizar' }).click()
  await expect(page.getByText('Servicio temporalmente no disponible')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Validar y previsualizar' })).toBeEnabled()
  await page.locator('input[type=file]').setInputFiles(upload)
  await page.getByRole('button', { name: 'Validar y previsualizar' }).click()
  await expect(page.getByText('Fila 2')).toBeVisible()
  expect(attempts).toBe(2)
})
