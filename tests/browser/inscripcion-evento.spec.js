import { expect, test } from '@playwright/test'

test('inscripción pública: descripción, condiciones y formulario responsivo', async ({ page }) => {
  await page.addInitScript(() => {
    window.turnstile = { render: () => 1, reset: () => {}, remove: () => {} }
  })
  await page.route('**/api/v1/public/eventos/777/inscripcion', route => route.fulfill({
    status: 200,
    contentType: 'application/json',
    body: JSON.stringify({
      id: 777, nombre: 'Encuentro de jóvenes', descripcion: 'Un espacio para compartir y crecer.',
      tiene_imagen: false, inscripcion_inicio: '2026-12-01T08:00:00-05:00',
      inscripcion_fin: '2026-12-30T18:00:00-05:00',
      recaudo: 'Retiro 2027', recaudo_descripcion: 'Apoya nuestra jornada espiritual.',
      precio: 90000, reserva: { modalidad: 'minimo', minimo: 30000, horas: null },
      tipos_documento: [{ id: 1, nombre: 'Cédula de ciudadanía' }], sitio: 'site-key-de-prueba',
    }),
  }))
  await page.goto('/?view=inscripcion-evento&id=777')
  await expect(page.getByRole('heading', { name: 'Encuentro de jóvenes' })).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Acerca de este evento' })).toBeVisible()
  await expect(page.getByText('Un espacio para compartir y crecer.')).toBeVisible()
  await expect(page.getByText('Apoya nuestra jornada espiritual.')).toHaveCount(0)
  await expect(page.getByRole('heading', { name: /Sobre el recaudo/ })).toHaveCount(0)
  await expect(page.getByText('Retiro 2027')).toBeVisible()
  await expect(page.getByText(/Por abono mínimo/)).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Reserva tu participación' })).toBeVisible()
  await expect(page.getByText('Tipo de documento')).toBeVisible()
  await expect(page.getByText('Número de documento')).toBeVisible()
  await expect(page.getByText('Código del evento')).toBeVisible()
  await expect(page.getByRole('button', { name: /Confirmar inscripción/ })).toBeDisabled()
  // Prueba ejecutada en Desktop Chrome y Pixel 7 según los proyectos de Playwright.
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(1)
})
