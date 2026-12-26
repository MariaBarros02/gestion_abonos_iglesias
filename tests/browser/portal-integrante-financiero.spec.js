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
  await page.route('**'+prefix+'/movimientos?*',r=>{
    const query=new URL(r.request().url()).searchParams
    const kind=query.get('seccion')
    const isReceived=kind==='recibidos'
    return r.fulfill({contentType:'application/json',body:JSON.stringify({
      total:1,items:[{
        id:1,nombre:'Retiro de prueba',tipo:'abono',fecha:'2026-12-20',
        monto:isReceived?'10000.00':'30000.00',moneda:'COP',metodo:'Efectivo',
        estado:'Aplicado',destino:'Mi compromiso',
        origen:isReceived?'Aporte recibido de un tercero':'Propio',
      }],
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
  await expect(page.getByRole('heading',{name:'Hola, Persona Ejemplo'})).toBeVisible()
  await expect(page.getByText('Retiro de prueba')).toBeVisible()
  await page.getByRole('button',{name:'Mis abonos'}).click()
  await expect(page.getByRole('cell',{name:'30.000,00',exact:false})).toBeVisible()
  await page.getByRole('button',{name:'Mis aportes'}).click()
  await expect(page.getByText('Para otras personas')).toBeVisible()
  await page.getByRole('button',{name:'Aportes recibidos de terceros'}).click()
  await expect(page.getByText('Aporte recibido de un tercero')).toBeVisible()
  await expect(page.getByText('Nombre privado de tercero')).toHaveCount(0)
  await page.getByRole('button',{name:'Salir'}).click()
  await expect(page.getByRole('heading',{name:'Consulta tus aportes'})).toBeVisible()
  await expect(page.getByText('Persona Ejemplo')).toHaveCount(0)
})
test('Portal personal deshabilitado: no ofrece consulta de identidad',async({page})=>{
  await setup(page,false)
  await page.goto('/?view=mis-aportes')
  await expect(page.getByText('Esta consulta todavía no está habilitada.')).toBeVisible()
  await expect(page.getByRole('button',{name:'Consultar información'})).toHaveCount(0)
})
