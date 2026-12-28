<script setup>
import { computed, ref } from 'vue'
import { language, t } from './i18n.js'

const props = defineProps({
  iglesia: { type: Object, default: null },
  logoVersion: { type: Number, default: 0 },
  activeView: { type: String, default: 'inicio' },
  adminUrl: { type: String, required: true },
  portalUrl: { type: String, required: true },
})
const menuOpen = ref(false)
const name = computed(() => props.iglesia?.nombre || t('portal'))
const logo = computed(() => props.iglesia?.logo_url
  ? `${props.iglesia.logo_url}?v=${props.logoVersion}` : '/icon-192.png')
const links = computed(() => [
  { id: 'inicio', title: language.value === 'es' ? 'Inicio' : 'Home', href: props.portalUrl },
  { id: 'eventos', title: t('eventsNav'), href: `${props.portalUrl}#eventos` },
  { id: 'registro', title: t('selfRegistration'), href: `/?view=registro&lang=${language.value}` },
  { id: 'mis-aportes', title: language.value === 'es' ? 'Abonos y aportes' : 'Payments and contributions',
    href: `/?view=mis-aportes&lang=${language.value}` },
])
const isActive = id => props.activeView === id || (id === 'inicio' && props.activeView === 'eventos')
function closeMenu() { menuOpen.value = false }
function onNavigate(event) {
  // En formularios con datos editados, consultar antes de abandonar la vista.
  const form = document.querySelector('main form')
  if (form && !form.dataset.noNavigationWarning) {
    const fields = [...form.querySelectorAll('input:not([type=hidden]), textarea, select')]
    const hasEdits = fields.some(field => {
      if (field.disabled) return false
      if (field.type === 'checkbox' || field.type === 'radio') return field.checked !== field.defaultChecked
      if (field.tagName === 'SELECT') return [...field.options].some(option => option.selected !== option.defaultSelected)
      return field.value !== field.defaultValue
    })
    if (hasEdits && !window.confirm(language.value === 'es'
      ? 'Hay información sin guardar. ¿Deseas salir de esta página?'
      : 'You have unsaved changes. Leave this page?')) {
      event.preventDefault()
      return
    }
  }
  closeMenu()
}
</script>

<template>
  <header class="site-header public-header">
    <div class="page-width public-header-inner">
      <a class="brand public-header-brand" :href="portalUrl" @click="onNavigate">
        <img :src="logo" alt="" width="36" height="36">
        <span>{{ name }}</span>
      </a>
      <div class="public-header-actions">
        <label class="sr-only" for="public-header-language">{{ t('language') }}</label>
        <select id="public-header-language" v-model="language" class="language-select public-header-language"
          :aria-label="t('language')">
          <option value="es" lang="es">Español</option>
          <option value="en" lang="en">English</option>
        </select>
        <button type="button" class="public-menu-toggle" :aria-expanded="menuOpen"
          aria-controls="public-primary-navigation"
          :aria-label="menuOpen ? (language === 'es' ? 'Cerrar menú' : 'Close menu')
            : (language === 'es' ? 'Abrir menú' : 'Open menu')"
          @click="menuOpen = !menuOpen">
          <span></span><span></span><span></span>
        </button>
      </div>
      <nav id="public-primary-navigation" class="public-header-navigation"
        :class="{ 'public-header-navigation--open': menuOpen }"
        :aria-label="language === 'es' ? 'Navegación pública' : 'Public navigation'">
        <a v-for="link in links" :key="link.id" :href="link.href"
          :aria-current="isActive(link.id) ? 'page' : undefined"
          @click="onNavigate">{{ link.title }}</a>
        <a :href="adminUrl" class="public-login-link"
          :aria-current="activeView === 'admin' ? 'page' : undefined" @click="onNavigate">
          {{ t('login') }}
        </a>
      </nav>
    </div>
  </header>
</template>
