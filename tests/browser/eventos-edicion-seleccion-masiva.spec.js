import { expect, test } from '@playwright/test'

async function setup(page) {
  await page.route('**/api/v1/auth/sesion', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ id: 18, rol: 'pastoral', nombre: 'Pastoral de pruebas' }),
  }))
  const paid = {
    tipo: 'evento', id: 10, nombre: 'Retiro con valor individual de inscripción',
    descripcion: 'Actividad de prueba', inicio: '2030-02-05T12:00:00Z',
    fin: '2030-02-06T12:00:00Z', inscripcion_inicio: '2030-01-01T12:00:00Z',
    inscripcion_fin: '2030-02-01T12:00:00Z', capacidad: 150,
    estado: 'activo', publicado: true, publico: true, autoinscripcion: false,
    edad_min: null, edad_max: null, generos: [], seleccion_individual: false,
    recaudo_id: 70, recaudo: 'Recaudo vinculado', inscritos: 3,
    asegurados: 2, temporales: 0, disponibles: 148,
  }
  await page.route('**/api/v1/admin/eventos/gestion?*', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ items: [paid], siguiente_offset: null }),
  }))
  await page.route('**/api/v1/admin/eventos/10', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({
      politica: { modalidad: 'minimo', minimo: '30000' }, elegibles: [],
      inscripciones: [{
        id: 1, nombre: 'Participante de prueba', documento: 'TEST-001',
        estado: 'activa', cupo: 'asegurado', abonado: '0.00',
        compromiso: '120000.00', pendiente: '120000.00', importe_por_conciliar: '0.00',
      }],
    }),
  }))
  await page.route('**/api/v1/admin/recaudos/70', route => route.fulfill({
    status: 200, contentType: 'application/json', body: JSON.stringify({
      id: 70, nombre: 'Recaudo vinculado', descripcion: 'Pago del evento',
      categoria_id: 1, modalidad: 'fijo', precio: '120000.00', meta: null,
      responsable_id: null, permanente: false, participantes: [], etapas: [],
    }),
  }))
  await page.route('**/api/v1/admin/catalogos/categorias', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: '[{"id":1,"nombre":"Actividad","activo":true}]',
  }))
  const people = Array.from({ length: 115 }, (_, i) => ({
    id: i + 1, documento: 'TEST-' + String(i + 1).padStart(4, '0'),
    nombres: 'Integrante', apellidos: 'Prueba ' + (i + 1), edad: 28,
    genero: 'NR', estado: 'activo', ministerio_ids: [], ministerios: [],
  }))
  const offsets = []
  await page.route(/\/api\/v1\/admin\/integrantes\?/, route => {
    const url = new URL(route.request().url())
    const offset = Number(url.searchParams.get('offset') || 0)
    offsets.push(offset)
    const limit = Number(url.searchParams.get('limite') || 50)
    const items = people.slice(offset, offset + limit)
    return route.fulfill({
      status: 200, contentType: 'application/json',
      body: JSON.stringify({ items, total: people.length,
        siguiente_offset: offset + limit < people.length ? offset + limit : null }),
    })
  })
  return offsets
}

test('Eventos: editar un evento de pago abre el asistente desde detalle y conserva información financiera', async ({ page }) => {
  await setup(page)
  await page.goto('/admin/pastoral/eventos?lang=es')
  await page.getByRole('button', { name: 'Ver detalles' }).click()
  const detail = page.locator('.events-detail-dialog')
  await expect(detail).toBeVisible()
  await expect(detail).toContainText('120.000,00')
  await expect(detail).toContainText('Cupos ocupados')
  await expect(detail.locator('.events-stats > div')).toHaveCount(5)
  await expect(detail.locator('.events-stats')).toHaveCSS('grid-template-columns', /.+/)
  const eventName = page.locator('.events-activity-table .events-name-clamp')
  await expect(eventName).toHaveCSS('white-space', 'normal')
  await expect(eventName).toHaveCSS('max-height', 'none')
  await detail.getByRole('button', { name: 'Editar' }).click()
  const editor = page.locator('.activity-wizard-dialog')
  await expect(editor).toBeVisible()
  await expect(detail).toBeHidden()
  await expect(editor.getByLabel('Nombre')).toHaveValue('Retiro con valor individual de inscripción')
  await editor.getByRole('button', { name: 'Cerrar formulario de actividad' }).click()
  await expect(editor).toBeHidden()
})

test('Eventos: selección masiva recorre todas las páginas y respeta capacidad sin duplicar', async ({ page }) => {
  const offsets = await setup(page)
  await page.goto('/admin/pastoral/eventos?lang=es')
  await page.getByRole('button', { name: 'Crear actividad' }).click()
  const wizard = page.locator('.activity-wizard-dialog')
  await wizard.getByLabel('Nombre').fill('Evento de prueba masiva')
  await wizard.getByRole('button', { name: 'Siguiente' }).click()
  await wizard.getByLabel('Inicio del evento').fill('2030-02-05T12:00')
  await wizard.getByLabel('Fin del evento').fill('2030-02-06T12:00')
  await wizard.getByLabel('Inicio de inscripciones').fill('2030-01-01T12:00')
  await wizard.getByLabel('Capacidad').fill('2')
  await wizard.getByRole('button', { name: 'Siguiente' }).click()
  await wizard.getByRole('button', { name: 'Siguiente' }).click()
  await wizard.getByRole('checkbox', { name: /Selección individual/ }).check()
  await wizard.getByRole('button', { name: 'Agregar todos los integrantes' }).click()
  await expect(wizard.locator('#activity-audience-search-hint')).toBeVisible()
  await expect(wizard.locator('.events-bulk-controls [role=status]')).toContainText('115 seleccionados')
  await wizard.getByRole('button', { name: 'Siguiente' }).click()
  await wizard.getByRole('button', { name: 'Agregar todos los integrantes' }).click()
  await expect(wizard.getByText(/115 integrantes elegibles y solo 2 cupos/)).toBeVisible()
  await expect(wizard.locator('.events-bulk-controls [role=status]')).toContainText('0 seleccionados')
  await wizard.getByRole('button', { name: /Fechas/ }).click()
  await wizard.getByLabel('Capacidad').fill('150')
  await wizard.getByRole('button', { name: /Participantes/ }).click()
  await wizard.getByRole('button', { name: 'Agregar todos los integrantes' }).click()
  await expect(wizard.locator('.events-bulk-controls [role=status]')).toContainText('115 seleccionados')
  await wizard.getByRole('button', { name: 'Agregar todos los integrantes' }).click()
  await expect(wizard.locator('.events-bulk-controls [role=status]')).toContainText('115 seleccionados')
  await wizard.getByRole('button', { name: 'Quitar todos' }).click()
  await expect(wizard.locator('.events-bulk-controls [role=status]')).toContainText('0 seleccionados')
  expect(offsets).toContain(50)
  expect(offsets).toContain(100)
})

test('Eventos: editar un evento gratuito sin recaudo abre el modal y guarda sin datos financieros', async ({ page }) => {
  await setup(page)
  const free = {
    tipo: 'evento', id: 11, nombre: 'Actividad comunitaria gratuita',
    descripcion: 'Encuentro sin cobro', inicio: '2030-02-05T12:00:00Z',
    fin: '2030-02-06T12:00:00Z', inscripcion_inicio: '2030-01-01T12:00:00Z',
    inscripcion_fin: '2030-02-01T12:00:00Z', capacidad: 150,
    estado: 'activo', publicado: false, publico: false, autoinscripcion: false,
    edad_min: null, edad_max: null, generos: [], seleccion_individual: false,
    recaudo_id: null, recaudo: null, inscritos: 0, asegurados: 0,
    temporales: 0, disponibles: 150,
  }
  await page.route('**/api/v1/admin/eventos/gestion?*', route => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ items: [free], siguiente_offset: null }),
  }))
  await page.route('**/api/v1/admin/eventos/11', async route => {
    if (route.request().method() === 'PUT') {
      const payload = route.request().postDataJSON()
      expect(payload.recaudo_id).toBeNull()
      expect(payload.recaudo_datos).toBeNull()
      expect(payload.nombre).toBe('Actividad gratuita editada')
      return route.fulfill({
        status: 200, contentType: 'application/json', body: '{"id":11}',
      })
    }
    return route.fulfill({
      status: 200, contentType: 'application/json',
      body: '{"politica":{"modalidad":"inmediata"},"elegibles":[],"inscripciones":[]}',
    })
  })
  const errors = []
  page.on('pageerror', error => errors.push(error.message))
  await page.goto('/admin/pastoral/eventos?lang=es')
  await page.getByRole('button', { name: 'Ver detalles' }).click()
  await page.locator('.events-detail-dialog').getByRole('button', { name: 'Editar' }).click()
  const editor = page.locator('.activity-wizard-dialog')
  await expect(editor).toBeVisible()
  await expect(editor.getByLabel('Nombre')).toHaveValue('Actividad comunitaria gratuita')
  await expect(editor.locator('option[value="vinculado"]')).toHaveCount(0)
  await editor.getByLabel('Nombre').fill('Actividad gratuita editada')
  await editor.getByRole('button', { name: 'Siguiente' }).click()
  await editor.getByRole('button', { name: 'Siguiente' }).click()
  await expect(editor.locator('select').filter({ has: editor.locator('option[value="gratis"]') })).toHaveValue('gratis')
  await editor.getByRole('button', { name: 'Siguiente' }).click()
  await editor.getByRole('button', { name: 'Siguiente' }).click()
  await expect(editor.getByText(/Nuevos inscritos/)).toBeVisible()
  await editor.getByRole('button', { name: 'Guardar evento' }).click()
  await expect(editor).toBeHidden()
  expect(errors).toEqual([])
})
