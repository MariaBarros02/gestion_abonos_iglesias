// Nunca almacenar respuestas de la API, páginas personales ni credenciales.
const prefix = 'gestion-abonos-offline-'
const cacheName = `${prefix}v3`
const offlinePages = { es: '/offline.html', en: '/offline-en.html' }
const staticOfflineAssets = [...Object.values(offlinePages), '/offline.css']

self.addEventListener('install', (event) => {
  event.waitUntil(caches.open(cacheName).then(async cache => {
    await cache.addAll(staticOfflineAssets)
    await self.skipWaiting()
  }))
})

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const names = await caches.keys()
    await Promise.all(names.filter(name => name.startsWith(prefix) && name !== cacheName)
      .map(name => caches.delete(name)))
    await self.clients.claim()
  })())
})

self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url)
  if (event.request.method !== 'GET' || url.origin !== self.location.origin ||
      url.pathname.startsWith('/api/')) return

  if (url.pathname === '/offline.css') {
    event.respondWith(caches.match('/offline.css', { cacheName }).then(cached => cached || fetch(event.request)))
    return
  }

  if (event.request.mode === 'navigate') {
    event.respondWith(fetch(event.request).catch(async () => {
      const language = url.searchParams.get('lang') === 'en' ? 'en' : 'es'
      return await caches.match(offlinePages[language], { cacheName }) || Response.error()
    }))
  }
})
