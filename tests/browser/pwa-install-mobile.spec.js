import { expect, test } from '@playwright/test'

test('PWA: manifiesto instalable, botón de instalación y páginas públicas en móvil', async ({ page }) => {
  await page.route('**/api/v1/public/iglesia', route => route.fulfill({
    contentType: 'application/json', body: JSON.stringify({
      nombre: 'Iglesia de prueba', moneda: 'COP', horarios: [], color_principal: '#24476B',
      color_secundario: '#6B9AC4', telefono: null, correo: null, direccion: null,
    }),
  }))
  await page.route('**/api/v1/public/eventos?**', route => route.fulfill({
    contentType: 'application/json', body: '{"items":[],"siguiente_offset":null}',
  }))
  for (const width of [320, 390, 430, 768]) {
    await page.setViewportSize({ width, height: 812 })
    await page.goto('/?lang=es')
    await expect(page.locator('link[rel="manifest"]')).toHaveAttribute('href', '/manifest.webmanifest')
    const promotion = page.locator('.pwa-promotion-toast')
    if (width === 320) {
      await expect(promotion).toBeVisible()
      await expect(promotion.getByRole('button', { name: 'Descargar aplicación' })).toBeVisible()
      await promotion.getByRole('button', { name: 'Cerrar invitación' }).click()
      await expect(promotion).toHaveCount(0)
    } else {
      await expect(promotion).toHaveCount(0)
    }
    const install = page.locator('.site-footer-pwa').getByRole('button', { name: 'Instalar aplicación' })
    await expect(install).toBeVisible()
    await expect(page.locator('main').getByRole('button', { name: 'Instalar aplicación' })).toHaveCount(0)
    await expect(page.locator('.public-header').getByRole('button', { name: 'Instalar aplicación' })).toHaveCount(0)
    await expect(page.locator('.site-footer-pwa')).toContainText('Lleva nuestra iglesia contigo')
    await expect(page.locator('.site-footer-pwa')).toContainText('Disponible para tu dispositivo')
    await install.click()
    await expect(page.getByText('En el menú del navegador')).toBeVisible()
    const overflow = await page.evaluate(() =>
      document.documentElement.scrollWidth - document.documentElement.clientWidth)
    expect(overflow, 'No debe existir scroll horizontal de la página').toBeLessThanOrEqual(1)
  }

  await page.evaluate(() => {
    const event = new Event('beforeinstallprompt', { cancelable: true })
    event.prompt = async () => {}
    Object.defineProperty(event, 'userChoice', {
      value: Promise.resolve({ outcome: 'accepted' }),
    })
    window.dispatchEvent(event)
  })
  await page.getByRole('button', { name: 'Instalar aplicación' }).click()
  await page.evaluate(() => window.dispatchEvent(new Event('appinstalled')))
  await expect(page.getByRole('button', { name: 'Instalar aplicación' })).toHaveCount(0)

  const manifest = await (await page.request.get('/manifest.webmanifest')).json()
  expect(manifest.display).toBe('standalone')
  expect(manifest.icons.some(icon => icon.sizes === '192x192')).toBe(true)
  expect(manifest.icons.some(icon => icon.sizes === '512x512')).toBe(true)
  expect(manifest.shortcuts.some(link => link.url.includes('view=mis-aportes'))).toBe(true)
})

test('Portal financiero PWA: formulario compacto sin desplazamiento lateral', async ({ page }) => {
  await page.route('**/api/v1/public/mis-aportes/configuracion', route => route.fulfill({
    contentType: 'application/json', body: JSON.stringify({
      habilitado: false, sitio: null, tipos_documento: [], tiempo_inactividad_segundos: 600,
    }),
  }))
  await page.route('**/api/v1/public/iglesia', route => route.fulfill({
    contentType: 'application/json', body: JSON.stringify({
      nombre: 'Iglesia de prueba', moneda: 'COP', horarios: [], logo_url: null,
    }),
  }))
  for (const width of [320, 360, 390, 430]) {
    await page.setViewportSize({ width, height: 780 })
    await page.goto('/?view=mis-aportes')
    await expect(page.getByRole('heading', { name: 'Consulta tus aportes' })).toBeVisible()
    expect(await page.evaluate(() =>
      document.documentElement.scrollWidth - document.documentElement.clientWidth
    )).toBeLessThanOrEqual(1)
  }
})


test('Notificación PWA: desaparece en diez segundos, se muestra una vez por sesión', async ({ page }) => {
  await page.clock.install()
  await page.route('**/api/v1/public/iglesia', route => route.fulfill({
    contentType: 'application/json', body: JSON.stringify({
      nombre: 'Iglesia QA', moneda: 'COP', horarios: [], correo: null,
      telefono: null, direccion: null,
    }),
  }))
  await page.route('**/api/v1/public/eventos?**', route => route.fulfill({
    contentType: 'application/json', body: '{"items":[],"siguiente_offset":null}',
  }))
  await page.goto('/')
  const promotion=page.locator('.pwa-promotion-toast')
  await expect(promotion).toBeVisible()
  await page.clock.fastForward(10001)
  await expect(promotion).toHaveCount(0)
  await expect(page.locator('.site-footer-pwa').getByRole('button',{name:'Instalar aplicación'})).toBeVisible()
  await expect(page.locator('.pwa-install-placement')).toHaveCount(0)
  await page.reload()
  await expect(promotion).toHaveCount(0)
  await expect(page.getByRole('button',{name:'Descargar aplicación'})).toHaveCount(0)
})

test('Menú público compartido y promoción exclusiva de Inicio en móviles',async({page})=>{
  await page.route('**/api/v1/public/iglesia',route=>route.fulfill({
    contentType:'application/json', body:JSON.stringify({
      nombre:'Iglesia QA', moneda:'COP', horarios:[], logo_url:null,
    }),
  }))
  await page.route('**/api/v1/public/eventos?**',route=>route.fulfill({
    contentType:'application/json',body:'{"items":[],"siguiente_offset":null}',
  }))
  await page.route('**/api/v1/public/mis-aportes/configuracion',route=>route.fulfill({
    contentType:'application/json',body:'{"habilitado":false,"tipos_documento":[]}',
  }))
  for (const width of [320,375,390,430,768,1024,1440]) {
    await page.setViewportSize({width,height:840})
    for (const view of ['','registro','mis-aportes','inscripcion-evento','privacy','admin']) {
      const url=view ? '/?view='+view : '/'
      await page.goto(url)
      const nav=page.getByRole('navigation',{name:'Navegación pública'})
      if (width<=1040) {
        await page.getByRole('button',{name:'Abrir menú'}).click()
        await expect(nav).toBeVisible()
        await page.getByRole('button',{name:'Cerrar menú'}).click()
        await expect(nav).toBeHidden()
        await page.getByRole('button',{name:'Abrir menú'}).click()
      }
      await expect(nav.getByRole('link',{name:'Inicio'})).toBeVisible()
      await expect(nav.getByRole('link',{name:'Eventos'})).toBeVisible()
      await expect(nav.getByRole('link',{name:'Abonos y aportes'})).toBeVisible()
      await expect(nav.getByRole('link',{name:'Iniciar sesión'})).toBeVisible()
      const promo=page.locator('.pwa-promotion-toast')
      if (view) {
        await expect(promo).toHaveCount(0)
        await expect(page.locator('.site-footer-pwa')).toHaveCount(0)
        await expect(page.getByRole('button',{name:'Instalar aplicación'})).toHaveCount(0)
      }
      const overflow=await page.evaluate(()=>
        document.documentElement.scrollWidth-document.documentElement.clientWidth)
      expect(overflow,view+' at '+width+'px').toBeLessThanOrEqual(1)
    }
  }
})


test('PWA en footer: el botón y la notificación comparten el aviso nativo de instalación', async ({ page }) => {
  await page.route('**/api/v1/public/iglesia', route => route.fulfill({
    contentType:'application/json',body:'{"nombre":"Iglesia QA","moneda":"COP","horarios":[]}',
  }))
  await page.route('**/api/v1/public/eventos?**', route => route.fulfill({
    contentType:'application/json',body:'{"items":[],"siguiente_offset":null}',
  }))
  await page.goto('/')
  await page.locator('.pwa-promotion-close').click()
  await expect(page.locator('.pwa-promotion-toast')).toHaveCount(0)
  let prompts = 0
  await page.exposeFunction('capturePwaPrompt', () => { prompts++ })
  await page.evaluate(() => {
    const event = new Event('beforeinstallprompt', {cancelable:true})
    event.prompt = () => window.capturePwaPrompt()
    Object.defineProperty(event,'userChoice',{value:Promise.resolve({outcome:'accepted'})})
    window.dispatchEvent(event)
  })
  await page.locator('.site-footer-pwa').getByRole('button', {name:'Instalar aplicación'}).click()
  await expect.poll(() => prompts).toBe(1)
  await page.evaluate(() => window.dispatchEvent(new Event('appinstalled')))
  await expect(page.locator('.site-footer-pwa')).toHaveCount(0)
})
