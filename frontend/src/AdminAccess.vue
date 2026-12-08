<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'

import MinorAuthorization from './MinorAuthorization.vue'
import MembersPanel from './MembersPanel.vue'
import PastoralPanel from './PastoralPanel.vue'
import TechnicalPanel from './TechnicalPanel.vue'
import { ADMIN_PAGES, pageFor } from './adminRoutes.js'
import { language, t } from './i18n.js'

const emit = defineEmits(['institution-changed', 'session-changed'])

defineProps({ dateTime: { type: Intl.DateTimeFormat, required: true } })

const session = ref(null)
const email = ref('')
const password = ref('')
const busy = ref(true)
const error = ref('')
const recovery = ref(false)
const recoverySent = ref(false)
const changingPassword = ref(false)
const changeComplete = ref(false)
const currentPassword = ref('')
const newPassword = ref('')
const route = ref(location.pathname)
const routeParams = new URLSearchParams(location.search)
routeParams.delete('view')
const routeQuery = routeParams.size ? `?${routeParams}` : ''
const pages = computed(() => ADMIN_PAGES[session.value?.rol] || [])
const activePage = computed(() => pageFor(route.value, session.value?.rol) || pages.value[0])

/** Keep history, side navigation, and the mounted module in sync. */
function syncRoute() {
  if (!session.value) return
  const target = pageFor(location.pathname, session.value.rol)?.path || pages.value[0]?.path
  if (`${location.pathname}${location.search}` !== `${target}${routeQuery}`) history.replaceState(null, '', `${target}${routeQuery}`)
  route.value = target
}

function navigate(path) {
  if (!pageFor(path, session.value?.rol)) return
  if (location.pathname !== path) history.pushState(null, '', `${path}${routeQuery}`)
  route.value = path
  document.getElementById('contenido')?.scrollIntoView({ block: 'start' })
}

function endSession() {
  session.value = null
  emit('session-changed', null)
}

const headers = { 'X-Abonos-Request': '1' }

async function loadSession() {
  const response = await fetch('/api/v1/auth/sesion')
  if (response.ok) session.value = await response.json()
  else if (response.status === 401) session.value = null
  else throw new Error('session')
  emit('session-changed', session.value)
  syncRoute()
}

async function signIn() {
  changeComplete.value = false
  busy.value = true
  error.value = ''
  try {
    const response = await fetch('/api/v1/auth/login', {
      method: 'POST',
      headers: { ...headers, 'Content-Type': 'application/json' },
      body: JSON.stringify({ correo: email.value, clave: password.value }),
    })
    if (response.status === 401 || response.status === 422) error.value = 'loginFailed'
    else if (response.ok) await loadSession()
    else throw new Error('login')
  } catch {
    error.value = 'sessionFailed'
  } finally {
    password.value = ''
    busy.value = false
  }
}

async function requestReset() {
  busy.value = true
  error.value = ''
  recoverySent.value = false
  try {
    const response = await fetch('/api/v1/auth/solicitar-recuperacion', {
      method: 'POST',
      headers: { ...headers, 'Content-Type': 'application/json' },
      body: JSON.stringify({ correo: email.value, idioma: language.value }),
    })
    if (!response.ok) throw new Error('recovery')
    recoverySent.value = true
  } catch {
    error.value = 'sessionFailed'
  } finally {
    busy.value = false
  }
}

async function changePassword() {
  busy.value = true
  error.value = ''
  try {
    const response = await fetch('/api/v1/auth/cambiar-clave', {
      method: 'POST',
      headers: { ...headers, 'Content-Type': 'application/json' },
      body: JSON.stringify({ actual: currentPassword.value, nueva: newPassword.value }),
    })
    if (response.status === 400 || response.status === 422) error.value = 'invalidPassword'
    else if (response.status === 401) endSession()
    else if (response.ok) {
      endSession()
      changeComplete.value = true
      changingPassword.value = false
    } else throw new Error('password')
  } catch {
    error.value = 'sessionFailed'
  } finally {
    currentPassword.value = ''
    newPassword.value = ''
    busy.value = false
  }
}

async function signOut() {
  busy.value = true
  error.value = ''
  try {
    const response = await fetch('/api/v1/auth/logout', { method: 'POST', headers })
    if (!response.ok) throw new Error('logout')
    endSession()
  } catch {
    error.value = 'sessionFailed'
  } finally {
    busy.value = false
  }
}

onMounted(async () => {
  window.addEventListener('popstate', syncRoute)
  try {
    await loadSession()
  } catch {
    error.value = 'sessionFailed'
  } finally {
    busy.value = false
  }
})
onBeforeUnmount(() => window.removeEventListener('popstate', syncRoute))
defineExpose({ signOut })
</script>

<template>
  <div class="workspace-shell" :class="{ 'workspace-shell--guest': !session }">
    <aside v-if="session" class="workspace-sidebar" :aria-label="t('navigation')">
      <div class="workspace-sidebar-title">{{ t(session.rol === 'tecnico' ? 'technicalPanel' : 'admin') }}</div>
      <nav :aria-label="t('navigation')">
        <template v-if="session.rol === 'tecnico'">
          <a :href="`/?lang=${language}`">{{ t('publicPortal') }}</a>
          <span class="workspace-sidebar-group">{{ t('accountArea') }}</span>
          <a :href="`${pages[1].path}${routeQuery}`" :aria-current="activePage.path === pages[1].path ? 'page' : undefined"
            @click.prevent="navigate(pages[1].path)">{{ t(pages[1].label) }}</a>
          <span class="workspace-sidebar-group">{{ t('technicalOperations') }}</span>
          <a v-for="page in pages.filter((item) => item.tab !== 'access')" :key="page.path"
            :href="`${page.path}${routeQuery}`" :aria-current="activePage.path === page.path ? 'page' : undefined"
            @click.prevent="navigate(page.path)">{{ t(page.label) }}</a>
          <span class="workspace-sidebar-group">{{ t('crossCutting') }}</span>
          <a href="/api/docs">{{ t('apiDocs') }}</a>
        </template>
        <template v-else>
          <a v-for="page in pages" :key="page.path" :href="`${page.path}${routeQuery}`"
            :aria-current="activePage.path === page.path ? 'page' : undefined"
            @click.prevent="navigate(page.path)">{{ t(page.label) }}</a>
        </template>
      </nav>
      <div class="workspace-sidebar-identity">
        <p>{{ session.nombre }}<br><small>{{ t(session.rol) }}</small></p>
        <button type="button" class="workspace-sidebar-action" :aria-expanded="changingPassword"
          @click="changingPassword = !changingPassword">{{ t('changePassword') }}</button>
        <form v-if="changingPassword" class="workspace-password-form" @submit.prevent="changePassword">
          <label for="account-current-password">{{ t('currentPassword') }}</label>
          <input id="account-current-password" v-model="currentPassword" type="password" autocomplete="current-password" maxlength="128" required>
          <label for="account-new-password">{{ t('newPassword') }}</label>
          <input id="account-new-password" v-model="newPassword" type="password" autocomplete="new-password" minlength="12" maxlength="128" required>
          <button class="workspace-sidebar-action" type="submit" :disabled="busy">{{ t('save') }}</button>
        </form>
      </div>
    </aside>
  <main id="contenido" class="access-panel" :class="{ 'access-panel-wide': session }" tabindex="-1">
    <div class="workspace-breadcrumb">{{ t('publicPortal') }} / {{ t('admin') }}<template v-if="session"> / {{ t(activePage.label) }}</template></div>
    <h1>{{ session ? t(activePage.label) : t('admin') }}</h1>
    <p v-if="changeComplete" role="status" class="workspace-notice">{{ t('passwordSaved') }}</p>
    <p v-if="error" role="alert" class="workspace-notice">{{ t(error) }}</p>
    <div v-if="!session" class="info-panel access-card">
      <form v-if="recovery" class="space-y-3" @submit.prevent="requestReset">
        <label for="recovery-email">{{ t('email') }}</label>
        <input id="recovery-email" v-model="email" type="email" autocomplete="email" required maxlength="254">
        <button type="submit" class="button button-primary" :disabled="busy">{{ t('sendReset') }}</button>
        <p v-if="recoverySent" role="status">{{ t('resetAccepted') }}</p>
        <button type="button" class="text-button" @click="recovery = false; error = ''">{{ t('login') }}</button>
      </form>
      <form v-else class="space-y-3" @submit.prevent="signIn">
        <label for="email">{{ t('email') }}</label>
        <input id="email" v-model="email" type="email" autocomplete="username" required maxlength="254">
        <label for="password">{{ t('password') }}</label>
        <input id="password" v-model="password" type="password" autocomplete="current-password" required maxlength="128">
        <button type="submit" class="button button-primary" :disabled="busy">
          {{ busy ? t('loading') : t('login') }}
        </button>
        <button type="button" class="text-button ms-3" @click="recovery = true; recoverySent = false; error = ''">
          {{ t('forgotPassword') }}
        </button>
      </form>
    </div>
    <section v-if="session && activePage.module === 'members'" class="workspace-section">
      <MembersPanel :pastoral="session.rol === 'pastoral'" @session-ended="endSession" />
    </section>
    <section v-else-if="session && activePage.module === 'minors'" class="workspace-section">
      <MinorAuthorization :date-time="dateTime" :can-review-retention="session.rol === 'pastoral'" @session-ended="endSession" />
    </section>
    <section v-else-if="session && activePage.module === 'technical'" class="workspace-section">
      <TechnicalPanel :date-time="dateTime" :active-tab="activePage.tab" @navigate="(tab) => navigate(pages.find((page) => page.tab === tab)?.path)"
        @session-ended="endSession" @institution-changed="emit('institution-changed')" />
    </section>
    <section v-else-if="session && activePage.module === 'pastoral'" class="workspace-section">
      <PastoralPanel :account-id="session.id" :date-time="dateTime" :active-tab="activePage.tab"
        @navigate="(tab) => navigate(pages.find((page) => page.tab === tab)?.path)" @session-ended="endSession"
        @institution-changed="emit('institution-changed')" />
    </section>
  </main>
  </div>
</template>
