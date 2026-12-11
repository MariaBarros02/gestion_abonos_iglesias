import { expect, test } from '@playwright/test'

const config = {
  habilitado: true, sitio: 'site-key-test', politica: { id: 12, version: '2.0' },
  fecha_actual: '2026-12-11', edad_mayoria: 18, menores_habilitados: true,
  catalogos: [
    { id: 1, tipo: 'documento', nombre: 'Cédula de ciudadanía' },
    { id: 2, tipo: 'documento', nombre: 'Tarjeta de identidad' },
    { id: 3, tipo: 'ministerio', nombre: 'Música' },
    { id: 4, tipo: 'ministerio', nombre: 'Servicio comunitario' },
  ],
}

async function setUp(page, { settings = {}, response = { estado: 'activo' } } = {}) {
  await page.addInitScript(() => {
    let complete
    window.turnstile = {
      render: (_element, opts) => { complete = opts.callback; complete('captcha-test'); return 9 },
      // Simula que la persona completa de nuevo el CAPTCHA después de un error.
      reset: () => { complete?.('captcha-test') },
      remove: () => {},
    }
  })
  const posted = []
  await page.route('**/api/v1/public/registro', async route => {
    if (route.request().method() === 'GET') {
      await route.fulfill({ status: 200, contentType: 'application/json',
        body: JSON.stringify({ ...config, ...settings }) })
      return
    }
    posted.push(JSON.parse(route.request().postData()))
    const value = typeof response === 'function' ? response(posted.length) : response
    await route.fulfill({ status: value.detail ? 409 : 201, contentType: 'application/json',
      body: JSON.stringify(value) })
  })
  await page.goto('/?view=registro')
  return { posted }
}

async function fillIdentity(page, { birth = '1990-03-08', document = '100200300' } = {}) {
  await page.locator('#registration-code').fill('CODIGO123')
  await page.locator('#registration-document-type').selectOption('1')
  await page.locator('#registration-document').fill(document)
  await page.locator('#registration-nombres').fill('María')
  await page.locator('#registration-apellidos').fill('García')
  await page.locator('#registration-nacimiento').fill(birth)
  await page.locator('#registration-privacy').check()
}

test('autoregistro: formulario accesible, campos intactos y confirmación adulto', async ({ page }) => {
  const { posted } = await setUp(page)
  await expect(page.getByRole('heading', { level: 1 })).toContainText('Autorregistro de integrantes')
  await expect(page.locator('.registration-hero-lede')).toContainText('Nos alegra')
  await expect(page.getByRole('heading', { name: 'Código de invitación' })).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Datos personales' })).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Contacto y participación' })).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Privacidad y seguridad' })).toBeVisible()
  await expect(page.locator('#registration-telefono')).toBeVisible()
  await expect(page.locator('#registration-correo')).toBeVisible()
  await expect(page.getByText('Servicio comunitario')).toBeVisible()
  await page.locator('#registration-code').focus()
  await page.keyboard.press('Tab')
  await expect(page.locator('#registration-document-type')).toBeFocused()
  await fillIdentity(page)
  await page.locator('#registration-telefono').fill('3201234567')
  await page.locator('#registration-correo').fill('persona@example.test')
  await page.getByLabel('Música').check()
  const submit = page.getByRole('button', { name: /Registrar/i, exact: true })
  await expect(submit).toBeEnabled()
  await submit.click()
  await expect(page.getByRole('heading', { name: '¡Bienvenido a la comunidad!' })).toBeVisible()
  expect(posted).toHaveLength(1)
  expect(posted[0]).toMatchObject({
    codigo: 'CODIGO123', documento: '100200300', nombres: 'María', apellidos: 'García',
    telefono: '3201234567', correo: 'persona@example.test', nacimiento: '1990-03-08',
    ministerio_ids: [3], acepta: true, politica_id: 12, captcha: 'captcha-test',
    representante: null,
  })
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(1)
})

test('autoregistro: representante de menor y estado pendiente', async ({ page }) => {
  const { posted } = await setUp(page, { response: { estado: 'pendiente' } })
  await fillIdentity(page, { birth: '2013-04-15' })
  await expect(page.locator('#registration-representative-name')).toBeVisible()
  await page.locator('#registration-representative-name').fill('Representante de prueba')
  await page.locator('#registration-representative-relation').selectOption('madre')
  await page.locator('#registration-representative-type').selectOption('1')
  await page.locator('#registration-representative-document').fill('123456')
  await page.locator('#registration-representative-phone').fill('3201234567')
  await page.getByRole('button', { name: /Registrar/i, exact: true }).click()
  await expect(page.getByRole('heading', { name: 'Tu solicitud está en revisión' })).toBeVisible()
  expect(posted[0].representante).toEqual({
    nombre: 'Representante de prueba', tipo_documento_id: 1, documento: '123456',
    relacion: 'madre', telefono: '3201234567',
  })
})

test('autoregistro: validación de nacimiento y conservación de datos tras error', async ({ page }) => {
  const { posted } = await setUp(page, {
    response: count => count === 1 ? { detail: 'codigo_invalido' } : { estado: 'activo' },
  })
  await fillIdentity(page)
  await page.locator('#registration-nacimiento').fill('2099-01-01')
  await expect(page.locator('#registration-nacimiento')).toHaveAttribute('aria-invalid', 'true')
  await expect(page.getByRole('button', { name: /Registrar/i, exact: true })).toBeDisabled()
  await page.locator('#registration-nacimiento').fill('1990-03-08')
  await page.getByRole('button', { name: /Registrar/i, exact: true }).click()
  await expect(page.locator('.registration-notice')).toBeVisible()
  await expect(page.locator('#registration-code-error')).toBeVisible()
  await expect(page.locator('#registration-code')).toHaveAttribute('aria-invalid', 'true')
  await expect(page.locator('#registration-nombres')).toHaveValue('María')
  await expect(page.locator('#registration-document')).toHaveValue('100200300')
  await expect(page.locator('#registration-privacy')).toBeChecked()
  await page.getByRole('button', { name: /Registrar/i, exact: true }).click()
  await expect(page.getByRole('heading', { name: '¡Bienvenido a la comunidad!' })).toBeVisible()
  expect(posted).toHaveLength(2)
})

test('autoregistro: bloqueo de menores deshabilitados y pantalla de cierre', async ({ page }) => {
  await setUp(page, { settings: { menores_habilitados: false } })
  await fillIdentity(page, { birth: '2018-05-05' })
  await expect(page.locator('#registration-birth-error')).toBeVisible()
  await expect(page.getByRole('button', { name: /Registrar/i, exact: true })).toBeDisabled()
  await expect(page.locator('#registration-representative-name')).toHaveCount(0)
  await page.unroute('**/api/v1/public/registro')
  await page.route('**/api/v1/public/registro', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ ...config, habilitado: false }),
  }))
  await page.reload()
  await expect(page.getByRole('heading', { name: 'El autoregistro no está disponible' })).toBeVisible()
  await expect(page.locator('#registration-code')).toHaveCount(0)
})


test('autoregistro: estado de carga antes de recibir catálogos', async ({ page }) => {
  await page.route('**/api/v1/public/registro', async route => {
    await new Promise(resolve => setTimeout(resolve, 800))
    await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(config) })
  })
  await page.goto('/?view=registro')
  await expect(page.getByRole('heading', { name: 'Preparando tu registro…' })).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Completa tu registro' })).toBeVisible()
})
