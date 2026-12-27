<script setup>
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { language } from './i18n.js'

const promptEvent = ref(null)
const instructionsOpen = ref(false)
const installed = ref(false)
const supported = ref(false)
const isAppleMobile = ref(false)
const canInstall = computed(() => supported.value && !installed.value)
const appleInstructions = computed(() => isAppleMobile.value)
const english = computed(() => language.value === 'en')
const showHelp = computed(() => instructionsOpen.value && canInstall.value)

function onBeforeInstallPrompt(event) {
  event.preventDefault()
  promptEvent.value = event
  supported.value = true
}
function onInstalled() {
  installed.value = true
  promptEvent.value = null
  instructionsOpen.value = false
}
async function install() {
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
    } catch { /* El navegador puede rechazar el aviso de instalación. */ }
  }
  instructionsOpen.value = true
}
onMounted(() => {
  const standalone = window.matchMedia('(display-mode: standalone)').matches || navigator.standalone === true
  installed.value = standalone
  isAppleMobile.value = /iPad|iPhone|iPod/.test(navigator.userAgent) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1)
  supported.value = window.isSecureContext && 'serviceWorker' in navigator && !standalone
  window.addEventListener('beforeinstallprompt', onBeforeInstallPrompt)
  window.addEventListener('appinstalled', onInstalled)
})
onUnmounted(() => {
  window.removeEventListener('beforeinstallprompt', onBeforeInstallPrompt)
  window.removeEventListener('appinstalled', onInstalled)
})
</script>

<template>
  <div v-if="canInstall" class="pwa-install">
    <button class="pwa-install-trigger" type="button" :aria-expanded="showHelp"
      aria-controls="pwa-install-instructions" @click="install">
      <svg aria-hidden="true" viewBox="0 0 24 24" width="17" height="17" fill="none"
        stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">
        <path d="M12 3v12m-4-4 4 4 4-4M5 17v3h14v-3"/>
      </svg>
      <span>{{ english ? 'Install app' : 'Instalar aplicación' }}</span>
    </button>
    <div v-if="showHelp" id="pwa-install-instructions" class="pwa-install-instructions"
      role="status">
      <p v-if="appleInstructions">{{ english ? 'In Safari, tap Share, then Add to Home Screen.' : 'En Safari, toca Compartir y luego Añadir a pantalla de inicio.' }}</p>
      <p v-else>{{ english ? 'In the browser menu, choose Install app or Add to Home Screen.' : 'En el menú del navegador, selecciona Instalar aplicación o Añadir a pantalla de inicio.' }}</p>
      <button type="button" class="pwa-install-dismiss" :aria-label="english ? 'Close instructions' : 'Cerrar instrucciones'"
        @click="instructionsOpen=false">{{ english ? 'Close' : 'Cerrar' }}</button>
    </div>
  </div>
</template>
