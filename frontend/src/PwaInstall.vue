<script setup>
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { language } from './i18n.js'

defineProps({ logoUrl: { type: String, default: '/icon-192.png' } })
const PROMOTION_KEY = 'abonos-pwa-promotion-shown'
const promptEvent = ref(null)
const instructionsOpen = ref(false)
const installed = ref(false)
const supported = ref(false)
const isAppleMobile = ref(false)
const promotion = ref(false)
const canInstall = computed(() => supported.value && !installed.value)
const english = computed(() => language.value === 'en')
let dismissTimer = null

function stopTimer() {
  if (dismissTimer !== null) clearTimeout(dismissTimer)
  dismissTimer = null
}
function dismiss() {
  stopTimer()
  promotion.value = false
}
function onBeforeInstallPrompt(event) {
  event.preventDefault()
  promptEvent.value = event
  supported.value = true
}
function onInstalled() {
  installed.value = true
  promptEvent.value = null
  instructionsOpen.value = false
  dismiss()
}
function showInstructions() {
  instructionsOpen.value = true
}
async function install() {
  if (!canInstall.value) return
  dismiss()
  if (promptEvent.value) {
    const event = promptEvent.value
    promptEvent.value = null
    try {
      await event.prompt()
      const choice = await event.userChoice
      if (choice?.outcome === 'accepted') {
        instructionsOpen.value = false
        return
      }
    } catch { /* El navegador no admite o rechazó la instalación directa. */ }
  }
  showInstructions()
}
onMounted(() => {
  const standalone = window.matchMedia('(display-mode: standalone)').matches ||
    navigator.standalone === true
  installed.value = standalone
  isAppleMobile.value = /iPad|iPhone|iPod/.test(navigator.userAgent) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1)
  supported.value = window.isSecureContext && 'serviceWorker' in navigator && !standalone
  window.addEventListener('beforeinstallprompt', onBeforeInstallPrompt)
  window.addEventListener('appinstalled', onInstalled)
  if (supported.value) {
    try {
      if (window.sessionStorage.getItem(PROMOTION_KEY) !== '1') {
        window.sessionStorage.setItem(PROMOTION_KEY, '1')
        promotion.value = true
      }
    } catch {
      // Un navegador con almacenamiento restringido permite cerrar la invitación.
      promotion.value = true
    }
    if (promotion.value) dismissTimer = setTimeout(dismiss, 10000)
  }
})
onUnmounted(() => {
  stopTimer()
  window.removeEventListener('beforeinstallprompt', onBeforeInstallPrompt)
  window.removeEventListener('appinstalled', onInstalled)
})
</script>

<template>
  <div v-if="canInstall" class="site-footer-pwa">
    <div class="site-footer-pwa-copy">
      <h2>{{ english ? 'Take our church with you' : 'Lleva nuestra iglesia contigo' }}</h2>
      <p>{{ english ? 'Check your contributions, events and services from your device.' :
        'Consulta tus aportes, eventos y servicios desde tu dispositivo.' }}</p>
    </div>

    <button type="button" class="site-footer-install-button"
      :aria-expanded="instructionsOpen" :aria-controls="instructionsOpen ? 'pwa-install-instructions' : undefined"
      @click="install">
      <svg class="site-footer-install-phone" aria-hidden="true" viewBox="0 0 24 24"
        fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">
        <rect x="6" y="2" width="12" height="20" rx="2.5"/><path d="M11 18h2"/>
      </svg>
      <span class="site-footer-install-text">
        <small>{{ english ? 'Available for your device' : 'Disponible para tu dispositivo' }}</small>
        <strong>{{ english ? 'Install application' : 'Instalar aplicación' }}</strong>
      </span>
      <svg class="site-footer-install-download" aria-hidden="true" viewBox="0 0 24 24"
        fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">
        <path d="M12 3v12m-4-4 4 4 4-4M5 17v3h14v-3"/>
      </svg>
    </button>

    <div v-if="instructionsOpen" id="pwa-install-instructions"
      class="site-footer-install-instructions" role="status">
      <p v-if="isAppleMobile">{{ english
        ? 'In Safari, tap Share and then Add to Home Screen.'
        : 'En Safari, toca Compartir y luego Añadir a pantalla de inicio.' }}</p>
      <p v-else>{{ english
        ? 'In the browser menu, select Install app or Add to Home Screen.'
        : 'En el menú del navegador, selecciona Instalar aplicación o Añadir a pantalla de inicio.' }}</p>
      <button type="button" @click="instructionsOpen=false">
        {{ english ? 'Close' : 'Cerrar' }}
      </button>
    </div>

    <Teleport to="body">
      <Transition name="pwa-toast">
        <aside v-if="promotion && canInstall" class="pwa-promotion-toast"
          :aria-label="english ? 'Application installation' : 'Instalación de aplicación'">
          <button type="button" class="pwa-promotion-close"
            :aria-label="english ? 'Dismiss app invitation' : 'Cerrar invitación'"
            @click="dismiss">×</button>
          <div class="pwa-promotion-identity">
            <img :src="logoUrl" alt="" width="36" height="36">
            <div>
              <strong>{{ english ? 'Download our application' : 'Descarga nuestra aplicación' }}</strong>
              <p>{{ english ? 'Easily access our church services from your device.' :
                'Accede fácilmente a los servicios de nuestra iglesia desde tu dispositivo' }}</p>
            </div>
          </div>
          <button class="button button-primary pwa-promotion-download" type="button" @click="install">
            {{ english ? 'Download application' : 'Descargar aplicación' }}
          </button>
        </aside>
      </Transition>
    </Teleport>
  </div>
</template>
