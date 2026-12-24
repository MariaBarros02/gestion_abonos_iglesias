import { expect, test } from '@playwright/test'

for (const role of ['pastoral', 'operador']) {
  test(`menores: ${role} revisa una autorización pendiente sin otorgar consentimiento automáticamente`, async ({ page }) => {
    await page.route('**/api/v1/auth/sesion', route => route.fulfill({
      status: 200, contentType: 'application/json',
      body: JSON.stringify({ id: 18, rol: role, nombre: 'Operador de prueba' }),
    }))
    await page.route('**/api/v1/admin/menores/tipos-documento', route => route.fulfill({
      status: 200, contentType: 'application/json', body: '[{"id":1,"nombre":"Documento de prueba"}]',
    }))
    await page.route('**/api/v1/admin/menores/politicas', route => route.fulfill({
      status: 200, contentType: 'application/json', body: '[]',
    }))
    let pending = true
    let submitted = null
    await page.route('**/api/v1/admin/menores/solicitudes?*', route => route.fulfill({
      status: 200, contentType: 'application/json',
      body: JSON.stringify({ items: pending ? [{
        id: 37, integrante_id: 88, nombre: 'Menor de prueba', edad: 13,
        representante: 'Representante de prueba', representante_relacion: 'madre',
        autorizada: '2026-12-18T14:00:00Z', ultimo_resultado: null,
      }] : [], siguiente_offset: null }),
    }))
    await page.route('**/api/v1/admin/menores/autorizaciones?*', route => route.fulfill({
      status: 200, contentType: 'application/json',
      body: JSON.stringify({ items: pending ? [] : [{
        id: 37, integrante_id: 88, nombre: 'Menor de prueba', edad: 13,
        representante: 'Representante de prueba', representante_relacion: 'madre',
        autorizada: '2026-12-18T14:00:00Z', ultimo_resultado: 'aprobado',
      }], siguiente_offset: null }),
    }))
    await page.route('**/api/v1/admin/menores/solicitudes/37/validacion', route => {
      submitted = route.request().postDataJSON()
      pending = false
      return route.fulfill({ status: 200, contentType: 'application/json', body: '{"resultado":"aprobado"}' })
    })
    await page.goto('/admin/menores?lang=es')
    const section = page.locator('.minor-pending-history')
    await expect(section).toContainText('Autorizaciones pendientes')
    await expect(section).toContainText('Menor de prueba')
    await section.getByRole('button', { name: 'Validar autorización' }).click()
    const review = page.getByRole('dialog', { name: /Validar autorización/ })
    await expect(review).toBeVisible()
    await expect(review.getByRole('button', { name: 'Guardar' })).toBeDisabled()
    await review.getByRole('checkbox', { name: /facultad de representación/ }).check()
    await review.getByRole('checkbox', { name: /autorización informada/ }).check()
    await review.getByRole('button', { name: 'Guardar' }).click()
    await expect(review).toBeHidden()
    expect(submitted).toMatchObject({
      resultado: 'aprobado', comprobada_representacion: true, comprobada_autorizacion: true,
    })
    await expect(section).toContainText('No hay autorizaciones pendientes.')
    await expect(page.locator('.minor-authorizations-approved')).toContainText('Menor de prueba')
  })
}
