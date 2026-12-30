import { expect, test } from '@playwright/test'

const prefix='/api/v1/public/mis-aportes'
const state={
  nombre:'Persona Ejemplo',moneda:'COP',zona:'America/Bogota',
  indicadores:{abonado:'40000.00',pendiente:'60000.00',excedente:'0.00',comprometido:'100000.00'},
  entregado:'80000.00',
  desglose_aportes:{propios:'30000.00',terceros:'50000.00',voluntarios:'0.00'},
  evolucion_aportes:[{mes:'2026-11',entregado:'30000.00'},{mes:'2026-12',entregado:'50000.00'}],
  compromisos:[{participante_id:1,recaudo_id:1,nombre:'Retiro de prueba',recaudo:'Recaudo',
    categoria:'Encuentros',estado:'activo',modalidad:'fijo',
    estado_participacion:'activo',compromiso:'100000.00',precio_adquirido:null,
    abonado:'40000.00',pendiente:'60000.00',excedente:'0.00',importe_por_conciliar:'0.00'}],
  recaudos_relacionados:[{id:1,nombre:'Recaudo de prueba',estado:'activo',
    dirigido:true,compromiso:true,historial:true}],
}
async function setup(page, active=true){
  await page.addInitScript(()=>{
    window.turnstile={
      render(_element,options){options.callback('CAPTCHA-FAKE-ONLY-MOCK');return 1},
      reset(){},remove(){},
    }
  })
  await page.route('**/api/v1/public/iglesia',r=>r.fulfill({
    contentType:'application/json',body:JSON.stringify({nombre:'Iglesia ejemplo',moneda:'COP',
      zona_horaria:'America/Bogota',locale:'es-CO',direccion:null,correo:null,
      telefono:null,horarios:[],logo_url:null,color_principal:'#24476B',
      color_secundario:'#6B9AC4'}),
  }))
  await page.route('**'+prefix+'/configuracion',r=>r.fulfill({
    contentType:'application/json',body:JSON.stringify({
      habilitado:active,sitio:active?'TEST-SITE-KEY':null,
      tipos_documento:[{id:1,nombre:'Cédula de ciudadanía'}],
      tiempo_inactividad_segundos:600,
    }),
  }))
  await page.route('**'+prefix+'/sesion',r=>r.fulfill({status:401,contentType:'application/json',
    body:'{"detail":"consulta_requerida"}'}))
  await page.route('**'+prefix+'/identificar',r=>{
    const payload=r.request().postDataJSON()
    expect(payload.tipo_documento_id).toBe(1)
    expect(payload.documento).toBe('00000123')
    expect(r.request().headers()['x-abonos-request']).toBe('1')
    return r.fulfill({contentType:'application/json',body:'{"autorizado":true}'})
  })
  await page.route('**'+prefix+'/resumen',r=>r.fulfill({
    contentType:'application/json',body:JSON.stringify(state),
  }))
  const history=[
    {id:1,nombre:'Retiro de prueba',tipo:'abono',tipo_visible:'Abono',fecha:'2026-12-20',
      monto:'30000.00',moneda:'COP',metodo:'Efectivo',estado:'Aplicado',naturaleza:'propio'},
    {id:2,nombre:'Retiro de prueba',tipo:'abono',tipo_visible:'Abono',fecha:'2026-12-20',
      monto:'50000.00',moneda:'COP',metodo:'Efectivo',estado:'Aplicado',naturaleza:'para_otros'},
    {id:3,nombre:'Retiro de prueba',tipo:'abono',tipo_visible:'Abono',fecha:'2026-12-20',
      monto:'10000.00',moneda:'COP',metodo:'Efectivo',estado:'Aplicado',naturaleza:'recibido'},
    {id:4,nombre:'Campaña voluntaria',tipo:'abono',tipo_visible:'Abono',fecha:'2026-12-20',
      monto:'12000.00',moneda:'COP',metodo:'Efectivo',estado:'Aplicado',naturaleza:'voluntario'},
  ]
  await page.route('**'+prefix+'/historial?*',r=>{
    const query=new URL(r.request().url()).searchParams
    const nature=query.get('naturaleza') || ''
    const selected=history.filter(m=>(!nature||nature===m.naturaleza) &&
      (!query.get('q') || m.nombre.toLowerCase().includes(query.get('q').toLowerCase())))
    const start=Number(query.get('offset')||0)
    const limit=Number(query.get('limite')||10)
    return r.fulfill({contentType:'application/json',body:JSON.stringify({
      total:selected.length,items:selected.slice(start,start+limit),
    })})
  })
  await page.route('**'+prefix+'/salir',r=>r.fulfill({status:204,body:''}))
}
test('Portal personal: identificación, resumen, abonos, aportes y salir',async({page})=>{
  await setup(page)
  await page.goto('/?view=mis-aportes')
  await expect(page.getByRole('heading',{name:'Consulta tus aportes'})).toBeVisible()
  await page.getByLabel('Tipo de documento').selectOption('1')
  await page.getByLabel('Número de documento').fill('00000123')
  await page.getByRole('button',{name:'Consultar información'}).click()
  await expect(page.getByRole('heading',{name:'Persona Ejemplo'})).toBeVisible()
  await expect(page.getByText('Retiro de prueba').first()).toBeVisible()
  await expect(page.getByRole('navigation',{name:'Secciones de consulta'}).getByRole('button')).toHaveCount(2)
  await expect(page.getByRole('button',{name:'Mis abonos'})).toHaveCount(0)
  await expect(page.getByRole('button',{name:'Mis aportes'})).toHaveCount(0)
  await page.getByRole('button',{name:'Abonos y aportes'}).click()
  await expect(page.getByRole('heading',{name:'Historial de movimientos'})).toBeVisible()
  await expect(page.locator('.member-desktop-history tbody tr')).toHaveCount(4)
  await expect(page.locator('.member-history-panel .member-kpis')).toHaveCount(0)
  await page.getByLabel('Naturaleza del aporte').selectOption('recibido')
  await expect(page.locator('.member-desktop-history tbody tr')).toHaveCount(1)
  await expect(page.locator('.member-desktop-history')).toContainText('Aporte recibido')
  await page.getByLabel('Naturaleza del aporte').selectOption('')
  await expect(page.locator('.member-desktop-history tbody tr')).toHaveCount(4)
  await expect(page.getByText('Nombre privado de tercero')).toHaveCount(0)
  await page.getByRole('button',{name:'Finalizar consulta'}).click()
  await expect(page.getByRole('heading',{name:'Consulta tus aportes'})).toBeVisible()
  await expect(page.getByText('Persona Ejemplo')).toHaveCount(0)
})
test('Portal personal deshabilitado: no ofrece consulta de identidad',async({page})=>{
  await setup(page,false)
  await page.goto('/?view=mis-aportes')
  await expect(page.getByText('Esta consulta todavía no está habilitada.')).toBeVisible()
  await expect(page.getByRole('button',{name:'Consultar información'})).toHaveCount(0)
})


test('Historial unificado: paginación 10, filtro en servidor y adaptación móvil',async({page})=>{
  await setup(page)
  const observed=[]
  const all=Array.from({length:24},(_,i)=>({
    id:100+i,nombre:i===23?'Campaña de música':'Retiro de prueba',
    tipo:'abono',tipo_visible:'Abono',fecha:'2026-12-20',monto:'1000.00',
    moneda:'COP',metodo:'Efectivo',estado:'Aplicado',
    naturaleza:i===23?'voluntario':'propio',
  }))
  await page.route('**'+prefix+'/historial?*',route=>{
    const params=new URL(route.request().url()).searchParams
    observed.push({offset:Number(params.get('offset')),limit:Number(params.get('limite')),
      nature:params.get('naturaleza'),q:params.get('q')})
    const selected=all.filter(item=>(!params.get('naturaleza')||item.naturaleza===params.get('naturaleza')) &&
      (!params.get('q')||item.nombre.toLowerCase().includes(params.get('q').toLowerCase())))
    const offset=Number(params.get('offset'))
    return route.fulfill({contentType:'application/json',body:JSON.stringify({
      total:selected.length,items:selected.slice(offset,offset+Number(params.get('limite'))),
    })})
  })
  await page.goto('/?view=mis-aportes')
  await page.getByLabel('Tipo de documento').selectOption('1')
  await page.getByLabel('Número de documento').fill('00000123')
  await page.getByRole('button',{name:'Consultar información'}).click()
  await page.getByRole('button',{name:'Abonos y aportes'}).click()
  await expect(page.locator('.member-desktop-history tbody tr')).toHaveCount(10)
  const pagination=page.getByRole('navigation',{name:'Páginas del historial financiero'})
  await expect(pagination).toContainText('24')
  await pagination.getByRole('button',{name:'Página 2'}).click()
  await expect(page.locator('.member-desktop-history tbody tr')).toHaveCount(10)
  expect(observed.at(-1)).toMatchObject({offset:10,limit:10})
  await page.getByLabel('Naturaleza del aporte').selectOption('voluntario')
  await expect(page.locator('.member-desktop-history tbody tr')).toHaveCount(1)
  expect(observed.at(-1)).toMatchObject({offset:0,limit:10,nature:'voluntario'})
  await expect(pagination.getByRole('button',{name:'Siguiente'})).toHaveCount(0)
  await page.setViewportSize({width:390,height:844})
  await expect(page.locator('.member-mobile-movement')).toHaveCount(1)
  await expect(page.locator('.member-mobile-movement')).toContainText('Campaña de música')
})

test('Consulta de menor con código pastoral: transmite el código y conserva CAPTCHA', async ({page})=>{
  await setup(page)
  let received
  await page.route('**'+prefix+'/identificar',route=>{
    received=route.request().postDataJSON()
    return route.fulfill({contentType:'application/json',body:'{"autorizado":true}'})
  })
  await page.goto('/?view=mis-aportes')
  await page.getByLabel('Tipo de documento').selectOption('1')
  await page.getByLabel('Número de documento').fill('00000123')
  await expect(page.getByLabel('Código de consulta de menor')).toHaveCount(0)
  await page.getByLabel('La consulta es para un menor de edad').check()
  await expect(page.getByLabel('Código de consulta de menor')).toBeVisible()
  await page.getByLabel('Código de consulta de menor').fill('AB12CD34EF56GH78IJ90KL12')
  await page.getByRole('button',{name:'Consultar información'}).click()
  await expect(page.getByRole('heading',{name:'Persona Ejemplo'})).toBeVisible()
  expect(received).toMatchObject({
    tipo_documento_id:1,documento:'00000123',
    codigo_menor:'AB12CD34EF56GH78IJ90KL12',
    captcha:'CAPTCHA-FAKE-ONLY-MOCK',
  })
  await expect(page.getByRole('button',{name:'Abonos y aportes'})).toBeVisible()
})

test('Campo de código: oculto para adultos y eliminado al cambiar a adulto', async ({page})=>{
  await setup(page)
  let payload
  await page.route('**'+prefix+'/identificar',route=>{
    payload=route.request().postDataJSON()
    return route.fulfill({contentType:'application/json',body:'{"autorizado":true}'})
  })
  await page.goto('/?view=mis-aportes')
  const minor = page.getByLabel('La consulta es para un menor de edad')
  const code = page.getByLabel('Código de consulta de menor')
  await expect(code).toHaveCount(0)
  await minor.check()
  await expect(code).toBeVisible()
  await code.fill('AB12CD34EF56GH78IJ90KL12')
  await minor.uncheck()
  await expect(code).toHaveCount(0)
  await page.getByLabel('Tipo de documento').selectOption('1')
  await page.getByLabel('Número de documento').fill('00000123')
  await page.getByRole('button',{name:'Consultar información'}).click()
  await expect(page.getByRole('heading',{name:'Persona Ejemplo'})).toBeVisible()
  expect(payload.codigo_menor).toBeNull()
})
