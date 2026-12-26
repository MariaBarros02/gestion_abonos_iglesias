import { expect, test } from '@playwright/test'

const period = { desde:'2026-12-01', hasta:'2026-12-31' }
const dashboard = {
  zona:'America/Bogota', moneda:'COP', ...period,
  kpis:{ recaudado_neto:'70000.00',pendiente_actual:'30000.00',
    recaudos_activos:1,eventos_activos:1,recibido:'100000.00',
    devuelto:'20000.00',abonos:2,anulaciones:1,traslados:1 },
  evolucion:[{dia:'2026-12-08',recibido:'100000',devuelto:'20000',neto:'70000'}],
  categorias:[{categoria_id:1,categoria:'Aportes',neto:'70000'}],
  recaudos:[{id:1,nombre:'Aporte de prueba',estado:'activo',categoria:'Aportes',
    modalidad:'fijo',meta:'100000',periodo_neto:'70000',acumulado_neto:'70000',
    compromiso:'100000',pendiente:'30000',excedente:'0'}],
  eventos:[{id:1,nombre:'Encuentro comunitario gratuito',estado:'activo',
    capacidad:10,inscritos:3,asegurados:2,temporales:0,ocupados:2,
    disponibles:8,sin_cupo:1,recaudo_id:null,periodo_neto:0,pendiente:0,
    inicio:'2030-02-10T10:00:00Z'}],
  recientes:[],
}
async function mock(page, role) {
  await page.route('**/api/v1/auth/sesion', r => r.fulfill({
    status:200,contentType:'application/json',
    body:JSON.stringify({ id:1,nombre:'Usuario de prueba',rol:role }),
  }))
  await page.route('**/api/v1/admin/dashboard?*', r => r.fulfill({
    status:200,contentType:'application/json',body:JSON.stringify(dashboard),
  }))
  await page.route('**/api/v1/admin/reportes/metadatos', r => r.fulfill({
    status:200,contentType:'application/json',
    body:JSON.stringify({ nombre:'Institución de prueba',moneda:'COP',
      zona:'America/Bogota',categorias:[{id:1,nombre:'Aportes'}] }),
  }))
  await page.route('**/api/v1/admin/reportes?*', r => r.fulfill({
    status:200,contentType:'application/json',
    body:JSON.stringify({total:1,items:[{fecha:'2026-12-08',recibido:'100000.00',
      devuelto:'20000.00',neto:'70000.00'}]}),
  }))
}
test('Pastoral: Dashboard inicial y Reportes con métricas provenientes del backend', async ({ page }) => {
  await mock(page,'pastoral')
  await page.goto('/admin?lang=es')
  await expect(page).toHaveURL(/\/admin\/dashboard/)
  await expect(page.locator('.analytics-header').getByRole('heading',{name:'Dashboard'})).toBeVisible()
  await expect(page.getByText(/70.000/).first()).toBeVisible()
  await page.getByRole('tab',{name:'Eventos'}).click()
  await expect(page.getByText('Encuentro comunitario gratuito')).toBeVisible()
  await page.goto('/admin/reportes?lang=es')
  await expect(page.locator('.analytics-header').getByRole('heading',{name:'Reportes'})).toBeVisible()
  await expect(page.getByText('1–1')).toBeVisible()
  await expect(page.getByRole('button',{name:'Exportar reporte'})).toBeVisible()
})
test('Operador: consulta permitida pero sin control para exportar', async ({page}) => {
  await mock(page,'operador')
  await page.goto('/admin?lang=es')
  await expect(page).toHaveURL(/\/admin\/dashboard/)
  await page.goto('/admin/reportes?lang=es')
  await expect(page.locator('.analytics-header').getByRole('heading',{name:'Reportes'})).toBeVisible()
  await expect(page.getByRole('button',{name:'Exportar reporte'})).toHaveCount(0)
})
test('Técnico: dashboard financiero no disponible por navegación administrativa', async ({page}) => {
  await mock(page,'tecnico')
  await page.goto('/admin/dashboard?lang=es')
  await expect(page).not.toHaveURL(/\/admin\/dashboard/)
  await expect(page.locator('.analytics-header').getByRole('heading',{name:'Dashboard'})).toHaveCount(0)
})

test('Dashboard muestra máximo cinco días y Ver más conserva el periodo', async ({ page }) => {
  await mock(page, 'pastoral')
  await page.unroute('**/api/v1/admin/dashboard?*')
  await page.route('**/api/v1/admin/dashboard?*', route => route.fulfill({
    contentType:'application/json',
    body:JSON.stringify({...dashboard, evolucion:Array.from({length:9}, (_,i) => ({
      dia:`2026-12-${String(i+1).padStart(2,'0')}`,
      recibido:'1000.00',devuelto:'100.00',neto:'900.00',
    }))}),
  }))
  await page.goto('/admin?lang=es')
  await page.getByText('Consultar los cinco valores diarios').click()
  await expect(page.locator('.analytics-data-details tbody tr')).toHaveCount(5)
  await expect(page.locator('.analytics-y-ticks span')).toHaveCount(5)
  await page.getByRole('button',{name:'Ver más'}).click()
  await expect(page).toHaveURL(/\/admin\/reportes\?/)
  await expect(page).toHaveURL(/tipo=recaudacion_periodo/)
  await expect(page.locator('#report-period')).toHaveValue('personalizado')
})
test('Reportes pagina de diez en diez y reinicia al buscar', async ({ page }) => {
  await mock(page, 'pastoral')
  await page.unroute('**/api/v1/admin/reportes?*')
  await page.route('**/api/v1/admin/reportes?*',route => {
    const query = new URL(route.request().url()).searchParams
    const offset = Number(query.get('offset') || 0)
    const search = query.get('q') || ''
    const total = search ? 1 : 23
    const count = Math.min(10,Math.max(0,total-offset))
    const items = Array.from({length:count},(_,i) => ({
      fecha:`2026-12-${String(offset+i+1).padStart(2,'0')}`,
      recibido:'1000.00', devuelto:'100.00',neto:'900.00',
    }))
    return route.fulfill({contentType:'application/json',body:JSON.stringify({total,items})})
  })
  await page.goto('/admin/reportes?lang=es')
  await expect(page.locator('.analytics-report .data-table tbody tr')).toHaveCount(10)
  await page.getByRole('button',{name:'Siguiente'}).click()
  await expect(page.locator('.analytics-report .data-table tbody tr')).toHaveCount(10)
  await page.locator('#report-search').fill('prueba')
  await expect(page.locator('.analytics-report .data-table tbody tr')).toHaveCount(1)
  await expect(page.locator('.analytics-report .data-table-pagination-summary')).toContainText('1')
  await page.getByRole('button',{name:'Limpiar búsqueda'}).click()
  await expect(page.locator('#report-search')).toHaveValue('')
})
