<script setup>
import { computed, onMounted, reactive, ref, watchEffect } from 'vue'

import AccountLink from './AccountLink.vue'
import AdminAccess from './AdminAccess.vue'
import EventEnrollment from './EventEnrollment.vue'
import PrivacyPolicy from './PrivacyPolicy.vue'
import SelfRegistration from './SelfRegistration.vue'
import MemberFinancialPortal from './MemberFinancialPortal.vue'
import PwaInstall from './PwaInstall.vue'
import { language, regionalFormats, t } from './i18n.js'

const view = new URLSearchParams(location.search).get('view')
const isAdmin = view === 'admin' || location.pathname === '/admin' || location.pathname.startsWith('/admin/')
const isPrivacy = view === 'privacy'
const isRegistration = view === 'registro'
const isMemberFinancial = view === 'mis-aportes'
const isEventEnrollment = view === 'inscripcion-evento'
const tokenPurpose = location.pathname === '/activar-cuenta' ? 'activar'
  : location.pathname === '/restablecer-contrasena' ? 'recuperar' : null
const portalUrl = computed(() => `/?lang=${language.value}`)
const adminUrl = computed(() => `/admin?lang=${language.value}`)
const privacyUrl = computed(() => `/?view=privacy&lang=${language.value}`)
const iglesia = ref(null)
const logoVersion = ref(0)
const cargaIglesia = ref('cargando')
const adminSession = ref(null)
const adminAccess = ref(null)
function updateAdminSession(value) { adminSession.value = value }
const secciones = reactive([
  { ruta: 'eventos', titulo: 'upcoming', vacio: 'noEvents' },
].map((seccion) => ({ ...seccion, items: [], siguiente: 0, estado: 'cargando', error: false })))

const nombre = computed(() => iglesia.value?.nombre || t('portal'))
const { dateTime, currency } = regionalFormats(iglesia)
function textOn(hex) {
  const rgb = [1, 3, 5].map((index) => parseInt(hex.slice(index, index + 2), 16) / 255)
    .map((channel) => channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4)
  const luminance = rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722
  const inkContrast = (luminance + 0.05) / 0.071777
  return inkContrast >= 4.5 ? '#1E293B' : luminance <= 0.1833 ? '#FFFFFF' : '#000000'
}
watchEffect(() => {
  const title = isAdmin ? t('admin') : isPrivacy ? t('privacy') : isMemberFinancial ? 'Mis aportes' : isRegistration ? t('selfRegistration') : tokenPurpose ? t(tokenPurpose === 'activar' ? 'activateAccount' : 'resetPassword') : ''
  document.title = title ? `${title} · ${nombre.value}` : nombre.value
  const color = (value, fallback) => /^#[\da-f]{6}$/i.test(value || '') ? value : fallback
  const primary = color(iglesia.value?.color_principal, '#143b47')
  const secondary = color(iglesia.value?.color_secundario, '#08776d')
  document.documentElement.style.setProperty('--brand-primary', primary)
  document.documentElement.style.setProperty('--brand-secondary', secondary)
  document.documentElement.style.setProperty('--on-primary', textOn(primary))
  document.documentElement.style.setProperty('--on-secondary', textOn(secondary))
  document.querySelector('meta[name="theme-color"]')?.setAttribute('content', primary)
  document.querySelector('link[rel="manifest"]')?.setAttribute('href',
    language.value === 'en' ? '/manifest-en.webmanifest' : '/manifest.webmanifest')
})

async function consultar(ruta) {
  const respuesta = await fetch(`/api/v1/public/${ruta}`, {
    signal: AbortSignal.timeout(10_000),
  })
  if (!respuesta.ok) throw new Error('No se pudo consultar el portal.')
  return respuesta.json()
}

async function cargarIglesia() {
  cargaIglesia.value = 'cargando'
  try {
    iglesia.value = await consultar('iglesia')
    cargaIglesia.value = 'lista'
    logoVersion.value += 1
  } catch {
    cargaIglesia.value = 'error'
  }
}

async function cargarSeccion(seccion) {
  seccion.estado = 'cargando'
  seccion.error = false
  try {
    const pagina = await consultar(`${seccion.ruta}?limite=6&offset=${seccion.siguiente}`)
    const ids = new Set(seccion.items.map((item) => `${item.tipo}:${item.id}`))
    seccion.items.push(...pagina.items.filter((item) => !ids.has(`${item.tipo}:${item.id}`)))
    seccion.siguiente = pagina.siguiente_offset
  } catch {
    seccion.error = true
  } finally {
    seccion.estado = 'lista'
  }
}

onMounted(() => {
  if (isMemberFinancial) {
    const robots=document.createElement('meta')
    robots.name='robots'
    robots.content='noindex, nofollow, noarchive'
    document.head.append(robots)
  }
  void cargarIglesia()
  if (!isAdmin && !isPrivacy && !isRegistration && !isMemberFinancial && !isEventEnrollment && !tokenPurpose) secciones.forEach((seccion) => void cargarSeccion(seccion))
})
</script>

<template>
  <div id="notice-layer" class="notice-layer"></div>
  <a class="skip-link" href="#contenido">{{ t('skip') }}</a>
  <header v-if="!isMemberFinancial" class="site-header">
    <div class="page-width flex flex-wrap items-center justify-between gap-x-8 gap-y-4 py-4">
      <a class="brand" :href="portalUrl">
        <img :src="iglesia?.logo_url ? `${iglesia.logo_url}?v=${logoVersion}` : '/icon-192.png'" alt="" width="36" height="36">
        <span>{{ nombre }}</span>
      </a>
      <div class="flex flex-wrap items-center gap-x-6 gap-y-3">
        <nav :aria-label="t('navigation')" class="flex flex-wrap gap-x-5 gap-y-2">
          <template v-if="!isAdmin && !isPrivacy && !isRegistration && !isMemberFinancial && !isEventEnrollment && !tokenPurpose">
            <a href="#eventos">{{ t('eventsNav') }}</a>
            <a href="#contacto">{{ t('contact') }}</a>
            <a :href="`/?view=registro&lang=${language}`">{{ t('selfRegistration') }}</a>
            <a :href="`/?view=mis-aportes&lang=${language}`">Consultar mis aportes</a>
          </template>
          <a v-else :href="portalUrl">{{ t('publicPortal') }}</a>
        </nav>
        <button v-if="isAdmin && adminSession" type="button" class="header-access" @click="adminAccess?.signOut()">{{ t('logout') }}</button>
        <a v-else class="header-access" :href="adminUrl">{{ t('login') }}</a>
        <select v-model="language" class="language-select" :aria-label="t('language')">
          <option value="es" lang="es">Español</option>
          <option value="en" lang="en">English</option>
        </select>
      </div>
    </div>
  </header>

  <div class="pwa-install-placement page-width"><PwaInstall /></div>

  <AccountLink v-if="tokenPurpose" :purpose="tokenPurpose" :admin-url="adminUrl" />
  <AdminAccess v-else-if="isAdmin" ref="adminAccess" :date-time="dateTime" @institution-changed="cargarIglesia"
    @session-changed="updateAdminSession" />
  <PrivacyPolicy v-else-if="isPrivacy" :date-time="dateTime" />
  <SelfRegistration v-else-if="isRegistration" :privacy-url="privacyUrl" />
  <MemberFinancialPortal v-else-if="isMemberFinancial" :iglesia="iglesia" :privacy-url="privacyUrl" />
  <EventEnrollment v-else-if="isEventEnrollment" />
  <main v-else id="contenido" tabindex="-1">
    <section class="hero">
      <div class="page-width hero-content portal-hero-layout">
        <div class="portal-hero-copy">
          <span class="portal-hero-eyebrow"><span aria-hidden="true">✦</span> {{ language === 'es' ? 'UNA COMUNIDAD PARA COMPARTIR' : 'A COMMUNITY TO BELONG TO' }}</span>
          <h1>{{ t('welcome') }}</h1>
          <p>{{ t('introduction') }}</p>
          <a class="button button-light portal-hero-cta" href="#eventos">{{ t('viewEvents') }} <span aria-hidden="true">↗</span></a>
        </div>
        <div class="portal-hero-art" aria-hidden="true">
          <span class="portal-art-halo portal-art-halo-one"></span>
          <span class="portal-art-halo portal-art-halo-two"></span>
          <div class="portal-art-center"><span>✦</span></div>
          <div class="portal-art-note"><span class="portal-art-note-icon">✧</span><span>{{ language === 'es' ? 'Encuentros que nos unen' : 'Moments that bring us together' }}</span></div>
        </div>
      </div>
    </section>

    <div class="page-width content">
      <div class="info-panel grid gap-8 sm:grid-cols-2 portal-essentials" :aria-busy="cargaIglesia === 'cargando'">
        <section aria-labelledby="horarios-titulo">
          <h2 id="horarios-titulo">{{ t('hours') }}</h2>
          <p v-if="cargaIglesia === 'cargando'" role="status">{{ t('loadingHours') }}</p>
          <p v-else-if="cargaIglesia === 'error'" role="status">{{ t('failedHours') }}</p>
          <ul v-else-if="iglesia?.horarios.length" class="space-y-1">
            <li v-for="(horario, indice) in iglesia.horarios" :key="indice">{{ horario }}</li>
          </ul>
          <p v-else>{{ t('noHours') }}</p>
        </section>
        <section id="contacto" aria-labelledby="contacto-titulo">
          <h2 id="contacto-titulo">{{ t('contact') }}</h2>
          <p v-if="cargaIglesia === 'cargando'" role="status">{{ t('loadingContact') }}</p>
          <template v-else-if="cargaIglesia === 'error'">
            <p role="status">{{ t('failedContact') }}</p>
            <button type="button" class="text-button" @click="cargarIglesia">{{ t('retry') }}</button>
          </template>
          <address v-else-if="iglesia?.direccion || iglesia?.correo || iglesia?.telefono" class="space-y-1 not-italic">
            <p v-if="iglesia.direccion">{{ iglesia.direccion }}</p>
            <p v-if="iglesia.correo">{{ iglesia.correo }}</p>
            <p v-if="iglesia.telefono">{{ iglesia.telefono }}</p>
          </address>
          <p v-else>{{ t('noContact') }}</p>
        </section>
      </div>

      <section v-for="seccion in secciones" :id="seccion.ruta" :key="seccion.ruta" class="listing"
        :aria-labelledby="`${seccion.ruta}-titulo`" :aria-busy="seccion.estado === 'cargando'">
        <div class="portal-listing-heading">
          <div>
            <span class="portal-section-eyebrow">{{ language === 'es' ? 'PARTICIPA Y CONECTA' : 'PARTICIPATE AND CONNECT' }}</span>
            <h2 :id="`${seccion.ruta}-titulo`">{{ t(seccion.titulo) }}</h2>
            <p>{{ language === 'es' ? 'Encuentra tu próximo encuentro y conoce las iniciativas de nuestra comunidad.' : 'Discover your next gathering and explore our community initiatives.' }}</p>
          </div>
          <span class="portal-listing-ornament" aria-hidden="true">✦</span>
        </div>
        <ul v-if="seccion.items.length" class="portal-event-grid">
          <li v-for="item in seccion.items" :key="`${item.tipo}-${item.id}`" class="listing-card portal-event-card">
            <article>
              <div class="portal-card-media">
                <img v-if="item.tiene_imagen" class="event-card-image" :src="item.tipo === 'recaudo' ? `/api/v1/public/eventos/recaudos/${item.id}/imagen` : `/api/v1/public/eventos/${item.id}/imagen`" :alt="`Imagen de ${item.nombre}`" loading="lazy">
                <div v-else class="portal-card-placeholder" aria-hidden="true"><span>✦</span></div>
                <span class="portal-card-badge">{{ item.tipo === 'recaudo' ? (language === 'es' ? 'Recaudo' : 'Fundraiser') : t(item.es_de_pago ? 'paid' : 'free') }}</span>
              </div>
              <div class="portal-card-body">
                <p v-if="item.inicio" class="event-time portal-card-date">
                  <span aria-hidden="true">◷</span><time :datetime="item.inicio">{{ dateTime.format(new Date(item.inicio)) }}</time>
                </p>
                <h3>{{ item.nombre }}</h3>
                <p v-if="item.descripcion" class="portal-card-description">{{ item.descripcion }}</p>
                <p v-else class="portal-card-description">{{ language === 'es' ? 'Conoce las actividades y participa con nuestra comunidad.' : 'Discover the activities and join our community.' }}</p>
                <div class="portal-card-footer">
                  <span v-if="item.precio_publico && currency" class="portal-card-price">{{ currency.format(item.precio_publico) }}</span>
                  <span v-else class="portal-card-price">{{ item.tipo === 'evento' && !item.es_de_pago ? t('free') : '' }}</span>
                  <a v-if="item.tipo === 'evento' && item.inscripcion_abierta" class="button button-primary portal-card-action"
                    :href="`/?view=inscripcion-evento&id=${item.id}&lang=${language}`">{{ language === 'es' ? 'Inscribirme' : 'Register' }} <span aria-hidden="true">↗</span></a>
                  <span v-else class="portal-card-unavailable">{{ item.tipo === 'recaudo' ? (language === 'es' ? 'Iniciativa comunitaria' : 'Community initiative') : (language === 'es' ? 'Inscripción no disponible' : 'Registration unavailable') }}</span>
                </div>
              </div>
            </article>
          </li>
        </ul>
        <p v-if="seccion.estado === 'cargando'" role="status">{{ t('loading') }}</p>
        <p v-else-if="seccion.error" role="status">{{ t('failedContent') }}</p>
        <p v-else-if="!seccion.items.length" class="empty-state">{{ t(seccion.vacio) }}</p>
        <button v-if="seccion.error || (seccion.items.length && seccion.siguiente !== null)"
          type="button" class="text-button" :disabled="seccion.estado === 'cargando'"
          @click="cargarSeccion(seccion)">{{ t(seccion.error ? 'retry' : 'more') }}</button>
      </section>
    </div>
  </main>

  <footer class="site-footer">
    <div class="page-width site-footer-content">
      <div class="site-footer-brand">
        <img :src="iglesia?.logo_url ? `${iglesia.logo_url}?v=${logoVersion}` : '/icon-192.png'" alt="" width="36" height="36">
        <div><strong>{{ nombre }}</strong><small>{{ t('portal') }}</small></div>
      </div>
      <a class="site-footer-link" :href="privacyUrl">{{ t('privacy') }}</a>
    </div>
  </footer>
</template>
