import { expect, test } from '@playwright/test'

test('usuarios: el correo cambia con el integrante y no retiene el anterior', async ({ page }) => {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 18, rol: 'pastoral', nombre: 'Pastoral de prueba' }),
  }))
  await page.route('**/api/v1/admin/usuarios?*', route => route.fulfill({
    status: 200, contentType: 'application/json', body: '{"items":[],"total":0,"siguiente_offset":null}',
  }))
  await page.route('**/api/v1/admin/integrantes?*', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ items: [
      { id: 1, nombres: 'Ana', apellidos: 'Prueba', documento: '100', tipo_documento: 'CC', correo: 'ana@example.test' },
      { id: 2, nombres: 'Luis', apellidos: 'Ejemplo', documento: '200', tipo_documento: 'CC', correo: null },
    ], siguiente_offset: null }),
  }))
  await page.goto('/admin/pastoral/usuarios?lang=es')
  const person = page.locator('#account-document')
  const email = page.locator('#account-email')
  await person.fill('Ana')
  await page.getByRole('option', { name: /Ana Prueba/ }).click()
  await expect(email).toHaveValue('ana@example.test')
  await email.fill('otro@example.test')
  await person.fill('Luis')
  await expect(email).toHaveValue('')
  await page.getByRole('option', { name: /Luis Ejemplo/ }).click()
  await expect(email).toHaveValue('')
  await person.fill('Ana')
  await page.getByRole('option', { name: /Ana Prueba/ }).click()
  await expect(email).toHaveValue('ana@example.test')
})

test('menú: Importaciones tiene nombre expandido e iconos ausentes al colapsar', async ({ page }) => {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 18, rol: 'operador', nombre: 'Operador de prueba' }),
  }))
  await page.route('**/api/v1/admin/importaciones/catalogos', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ documentos: [], medios: [], recaudos: [], ministerios: [], zona: 'America/Bogota' }),
  }))
  await page.goto('/admin/importaciones?lang=es')
  const nav = page.locator('#workspace-navigation')
  const importLink = nav.getByRole('link', { name: 'Importaciones' })
  await expect(importLink).toBeVisible()
  await expect(importLink.locator('.workspace-nav-entry-icon')).toBeVisible()
  await page.getByRole('button', { name: 'Cerrar menú' }).click()
  await expect(nav).toBeHidden()
  await expect(page.locator('.workspace-nav-compact')).toHaveCount(0)
  await expect(page.getByRole('button', { name: 'Abrir menú' })).toBeVisible()
  await page.getByRole('button', { name: 'Abrir menú' }).click()
  await expect(importLink).toBeVisible()
})
