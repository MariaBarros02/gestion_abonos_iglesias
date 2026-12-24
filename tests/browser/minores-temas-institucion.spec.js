import { expect, test } from '@playwright/test'

async function pastoral(page) {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 18, rol: 'pastoral', nombre: 'Pastoral de prueba' }),
  }))
}

test('menor: registro exige declaración y comprobaciones; muestra autorización aprobada', async ({ page }) => {
  await pastoral(page)
  let registered = null
  await page.route('**/api/v1/admin/menores/tipos-documento', route => route.fulfill({
    status: 200, contentType: 'application/json', body: JSON.stringify([{ id: 1, nombre: 'Documento de prueba' }]),
  }))
  await page.route('**/api/v1/admin/menores/politicas', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify([{ id: 5, version: '2026', publicada: '2020-01-01T00:00:00Z' }]),
  }))
  await page.route('**/api/v1/admin/menores/solicitudes?*', route => route.fulfill({
    status: 200, contentType: 'application/json', body: '{"items":[],"siguiente_offset":null}',
  }))
  await page.route('**/api/v1/admin/menores/autorizaciones?*', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ items: registered ? [{
      id: 9, integrante_id: 99, nombre: 'Menor Ficticio', edad: 6,
      representante: registered.representante_nombre, representante_relacion: 'madre',
      autorizada: registered.autorizada, ultimo_resultado: 'aprobado',
    }] : [], siguiente_offset: null }),
  }))
  await page.route('**/api/v1/admin/menores/registro-autorizado', route => {
    registered = route.request().postDataJSON()
    return route.fulfill({
      status: 201, contentType: 'application/json',
      body: '{"id":9,"estado":"activo","autorizacion":"aprobada"}',
    })
  })
  await page.goto('/admin/menores?lang=es')
  await expect(page.locator('.admin-info-banner--minor')).toContainText('Autorización de menores')
  const sections = await page.locator('.minor-pending-history, .minor-authorizations-approved').evaluateAll(
    elements => elements.map(element => element.classList.contains('minor-pending-history') ? 'pendientes' : 'registradas'),
  )
  expect(sections).toEqual(['pendientes', 'registradas'])
  const openRegistration = page.getByRole('button', { name: 'Registrar solicitud' })
  await openRegistration.click()
  await expect(page.getByRole('dialog', { name: 'Registrar solicitud' })).toBeVisible()
  await expect(page.getByLabel('Nombres', { exact: true })).toBeFocused()
  await page.getByLabel('Nombres', { exact: true }).fill('Menor')
  await page.getByLabel('Apellidos', { exact: true }).fill('Ficticio')
  await page.getByLabel('Tipo de documento del menor').selectOption('1')
  await page.getByLabel('Documento del menor', { exact: true }).fill('PRUEBA-MENOR-001')
  await page.getByLabel('Fecha de nacimiento').fill('2020-03-12')
  await page.getByLabel('Representante', { exact: true }).fill('Representante ficticio')
  await page.getByLabel('Tipo de documento del representante').selectOption('1')
  await page.getByLabel('Documento del representante', { exact: true }).fill('REP-PRUEBA')
  await page.getByLabel('Teléfono del representante').fill('3000000000')
  const submit = page.getByRole('button', { name: 'Registrar y autorizar menor' })
  await expect(submit).toBeDisabled()
  await page.getByRole('checkbox', { name: /Se comprobó la facultad de representación/ }).check()
  await expect(submit).toBeDisabled()
  await page.getByRole('checkbox', { name: /He verificado que el representante otorgó/ }).check()
  await page.getByLabel('Constancia de autorización otorgada').fill('Se obtuvo autorización expresa en reunión con representante legal.')
  await expect(submit).toBeEnabled()
  await submit.click()
  await expect(page.getByRole('dialog', { name: 'Registrar solicitud' })).toBeHidden()
  await expect(openRegistration).toBeFocused()
  await expect(page.locator('.minor-approved-card')).toContainText(['Menor Ficticio'])
  expect(registered.politica_id).toBe(5)
  expect(registered.comprobada_representacion).toBe(true)
  expect(registered.comprobada_autorizacion).toBe(true)
  expect(registered.declaracion).toContain('autorización expresa')
  await expect(page.locator('.minor-pending-history')).toBeVisible()
  await expect(page.locator('.minor-pending-history')).toContainText('No hay autorizaciones pendientes.')
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(1)
})

test('institución: guardados independientes y temas persistentes tras recarga', async ({ page }) => {
  await pastoral(page)
  const institution = {
    nombre: 'Institución inicial', direccion: 'Calle 1', correo: 'contacto@example.test',
    telefono: '3000000000', horarios: ['Domingo 9:00'],
    color_principal: '#143B47', color_secundario: '#08776D', logo_url: null,
    zona_horaria: 'America/Bogota', locale: 'es-CO', moneda: 'COP',
  }
  const updated = []
  await page.route('**/api/v1/public/iglesia', route => route.fulfill({
    status: 200, contentType: 'application/json', body: JSON.stringify(institution),
  }))
  await page.route('**/api/v1/admin/catalogos/**', route => route.fulfill({
    status: 200, contentType: 'application/json', body: '[]',
  }))
  await page.route(/\/api\/v1\/admin\/institucion\/(informacion|horarios|colores)$/, route => {
    const name = route.request().url().split('/').pop()
    const data = route.request().postDataJSON()
    updated.push({ name, method: route.request().method(), data })
    if (name === 'informacion') Object.assign(institution, data)
    if (name === 'horarios') institution.horarios = data.horarios
    if (name === 'colores') Object.assign(institution, data)
    return route.fulfill({ status: 200, contentType: 'application/json',
      body: JSON.stringify({ estado: 'guardado', seccion: name }) })
  })
  await page.goto('/admin/pastoral/institucion?lang=es')
  await expect(page.locator('.institution-theme-card')).toHaveCount(5)
  await page.locator('.institution-settings-form textarea').fill('Domingo 10:00')
  await page.locator('input[autocomplete=organization]').fill('Institución independiente')
  await page.getByRole('button', { name: 'Guardar información institucional' }).click()
  expect(updated).toHaveLength(1)
  await expect.poll(() => updated.length).toBe(1)
  expect(updated[0].name).toBe('informacion')
  expect(updated[0].method).toBe('PATCH')
  expect(updated[0].data).not.toHaveProperty('horarios')
  expect(updated[0].data).not.toHaveProperty('color_principal')
  await expect(page.locator('.institution-settings-form textarea')).toHaveValue('Domingo 10:00')
  await page.getByRole('button', { name: /Verde esperanza/ }).click()
  await expect(page.locator('#institution-primary-color')).toHaveValue('#326B50')
  await page.getByRole('button', { name: 'Guardar colores' }).click()
  await expect.poll(() => updated.length).toBe(2)
  expect(updated[1].name).toBe('colores')
  expect(updated[1].data).toEqual({ color_principal: '#326B50', color_secundario: '#A3C9A8' })
  expect(institution.horarios).toEqual(['Domingo 9:00'])
  await page.getByRole('button', { name: 'Guardar horarios' }).click()
  await expect.poll(() => updated.length).toBe(3)
  expect(updated[2].name).toBe('horarios')
  expect(updated[2].data).toEqual({ horarios: ['Domingo 10:00'] })
  await page.reload()
  await expect(page.locator('#institution-primary-color')).toHaveValue('#326B50')
  await expect(page.locator('input[autocomplete=organization]')).toHaveValue('Institución independiente')
  await expect(page.locator('.institution-settings-form textarea')).toHaveValue('Domingo 10:00')
})
