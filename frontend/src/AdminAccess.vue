<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'

import MinorAuthorization from './MinorAuthorization.vue'
import MembersPanel from './MembersPanel.vue'
import PaymentsPanel from './PaymentsPanel.vue'
import ImportsPanel from './ImportsPanel.vue'
import PastoralPanel from './PastoralPanel.vue'
import TechnicalPanel from './TechnicalPanel.vue'
import { ADMIN_PAGES, pageFor } from './adminRoutes.js'
import { resetViewPosition } from './navigationScroll.js'
import { language, t } from './i18n.js'
import ActionNotice from './ActionNotice.vue'

const emit = defineEmits(['institution-changed', 'session-changed'])

defineProps({ dateTime: { type: Intl.DateTimeFormat, required: true } })

const session = ref(null)
const email = ref('')
const password = ref('')
const busy = ref(true)
const error = ref('')
const recovery = ref(false)
const recoverySent = ref(false)
const passwordDialog = ref(null)
const passwordError = ref('')
const changeComplete = ref(false)
const currentPassword = ref('')
const newPassword = ref('')
const route = ref(location.pathname)
const routeParams = new URLSearchParams(location.search)
routeParams.delete('view')
const routeQuery = routeParams.size ? `?${routeParams}` : ''
const pages = computed(() => ADMIN_PAGES[session.value?.rol] || [])
const activePage = computed(() => pageFor(route.value, session.value?.rol) || pages.value[0])
const sidebarOpen = ref(true)
const expandedGroup = ref('')
const navigationGroups = computed(() => {
  const role = session.value?.rol
  if (role === 'tecnico') return [{ key: 'technical', label: 'navTechnical', pages: pages.value }]
  const groups = [
    { key: 'people', label: 'navPeople', matches: page => ['members', 'minors'].includes(page.module) || page.tab === 'usuarios' },
    { key: 'institution', label: 'navInstitution', matches: page => ['politicas-privacidad', 'institucion', 'auditoria'].includes(page.tab) },
    { key: 'activity', label: 'navActivity', matches: page => ['eventos', 'codigos'].includes(page.tab) || ['payments', 'imports'].includes(page.module) },
  ]
  return groups.map(group => ({ ...group, pages: pages.value.filter(group.matches) })).filter(group => group.pages.length)
})
watch(activePage, page => {
  const group = navigationGroups.value.find(item => item.pages.some(link => link.path === page?.path))
  if (group) expandedGroup.value = group.key
  // En la gestión de abonos móvil, el panel de navegación no debe tapar las acciones.
  if (page?.module === 'payments' && window.matchMedia('(max-width: 800px)').matches) sidebarOpen.value = false
}, { immediate: true })

/** The route is the only source of truth for main-section scroll and focus.
 * Filters, pagination, inline forms and modal actions never change the route. */
watch(route, async (current, previous) => {
  if (!session.value || !current || current === previous) return
  await nextTick()
  resetViewPosition()
}, { flush: 'post' })

/** Keep history, side navigation, and the mounted module in sync. */
function syncRoute() {
  if (!session.value) return
  const oldRecaudos = location.pathname === '/admin/pastoral/recaudos' && session.value.rol === 'pastoral'
  const target = pageFor(location.pathname, session.value.rol)?.path ||
    (oldRecaudos ? '/admin/pastoral/eventos' : pages.value[0]?.path)
  if (`${location.pathname}${location.search}` !== `${target}${routeQuery}`) history.replaceState(null, '', `${target}${routeQuery}`)
  route.value = target
}

function navigate(path) {
  if (!pageFor(path, session.value?.rol)) return
  if (location.pathname !== path) history.pushState(null, '', `${path}${routeQuery}`)
  route.value = path

}

function endSession() {
  closePasswordDialog()
  session.value = null
  sidebarOpen.value = true
  expandedGroup.value = ''
  emit('session-changed', null)
}

function openPasswordDialog() {
  passwordError.value = ''
  passwordDialog.value?.showModal()
}

function closePasswordDialog() {
  if (passwordDialog.value?.open) passwordDialog.value.close()
  currentPassword.value = ''
  newPassword.value = ''
  passwordError.value = ''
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
  passwordError.value = ''
  try {
    const response = await fetch('/api/v1/auth/cambiar-clave', {
      method: 'POST',
      headers: { ...headers, 'Content-Type': 'application/json' },
      body: JSON.stringify({ actual: currentPassword.value, nueva: newPassword.value }),
    })
    if (response.status === 400 || response.status === 422) passwordError.value = 'invalidPassword'
    else if (response.status === 401) endSession()
    else if (response.ok) {
      endSession()
      changeComplete.value = true
    } else throw new Error('password')
  } catch {
    passwordError.value = 'sessionFailed'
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
onBeforeUnmount(() => {
  window.removeEventListener('popstate', syncRoute)
  closePasswordDialog()
})
defineExpose({ signOut })
</script>

<template>
  <div class="workspace-shell" :class="{ 'workspace-shell--guest': !session, 'workspace-shell--collapsed': session && !sidebarOpen }">
    <aside v-if="session" class="workspace-sidebar" :class="{ 'workspace-sidebar--collapsed': !sidebarOpen }" :aria-label="t('navigation')">
      <button type="button" class="workspace-sidebar-toggle" aria-controls="workspace-navigation"
        :aria-expanded="sidebarOpen" :aria-label="t(sidebarOpen ? 'hideNavigation' : 'showNavigation')"
        :title="t(sidebarOpen ? 'hideNavigation' : 'showNavigation')" @click="sidebarOpen = !sidebarOpen">
        <span aria-hidden="true">{{ sidebarOpen ? '‹' : '☰' }}</span>
      </button>
      <nav v-show="sidebarOpen" id="workspace-navigation" :aria-label="t('navigation')">
        <section v-for="group in navigationGroups" :key="group.key" class="workspace-nav-group">
          <button type="button" class="workspace-nav-heading" :aria-expanded="expandedGroup === group.key"
            :aria-controls="`workspace-nav-${group.key}`"
            @click="expandedGroup = expandedGroup === group.key ? '' : group.key">
            {{ t(group.label) }} <span aria-hidden="true">{{ expandedGroup === group.key ? '−' : '+' }}</span>
          </button>
          <div :id="`workspace-nav-${group.key}`" class="workspace-nav-body"
            :class="{ 'workspace-nav-body--open': expandedGroup === group.key }"
            :inert="expandedGroup !== group.key" :aria-hidden="expandedGroup !== group.key">
            <div class="workspace-nav-links">
              <a v-for="page in group.pages" :key="page.path" :href="`${page.path}${routeQuery}`"
                :aria-current="activePage.path === page.path ? 'page' : undefined"
                @click.prevent="navigate(page.path)"><span v-if="page.module === 'imports'" class="workspace-nav-import-icon" aria-hidden="true">⇧</span>{{ page.module === 'payments' ? 'Abonos' : t(page.label) }}</a>
            </div>
          </div>
        </section>
        <a v-if="session.rol === 'tecnico'" href="/api/docs">{{ t('apiDocs') }}</a>
      </nav>
      <nav v-if="!sidebarOpen" class="workspace-nav-compact" :aria-label="t('navigation')">
        <a v-for="page in pages" :key="page.path" :href="`${page.path}${routeQuery}`"
          :title="page.module === 'payments' ? 'Abonos' : t(page.label)"
          :aria-label="page.module === 'payments' ? 'Abonos' : t(page.label)"
          :aria-current="activePage.path === page.path ? 'page' : undefined"
          @click.prevent="navigate(page.path)">
          <span aria-hidden="true">{{ page.module === 'imports' ? '⇧' : page.module === 'payments' ? '▣'
            : page.module === 'members' ? '♙' : page.module === 'minors' ? '♡'
            : page.tab === 'auditoria' ? '◷' : page.tab === 'eventos' ? '▦' : page.tab === 'codigos' ? '#'
            : page.tab === 'institucion' ? '⌂' : page.tab === 'usuarios' ? '♧' : '•' }}</span>
        </a>
      </nav>
      <div v-show="sidebarOpen" class="workspace-sidebar-identity">
        <p>{{ session.nombre }}<br><small>{{ t(session.rol) }}</small></p>
        <button type="button" class="workspace-sidebar-action" @click="openPasswordDialog">{{ t('changePassword') }}</button>
      </div>
    </aside>
  <main id="contenido" class="access-panel" :class="{ 'access-panel-wide': session }" tabindex="-1">
    <dialog v-if="session" ref="passwordDialog" class="password-dialog" aria-labelledby="change-password-title"
      @close="closePasswordDialog" @cancel="busy && $event.preventDefault()">
      <form class="password-dialog-content" @submit.prevent="changePassword">
        <h2 id="change-password-title">{{ t('changePassword') }}</h2>
        <ActionNotice v-if="passwordError" :code="passwordError" inline>{{ t(passwordError) }}</ActionNotice>
        <label for="account-current-password">{{ t('currentPassword') }}</label>
        <input id="account-current-password" v-model="currentPassword" type="password" autocomplete="current-password" maxlength="128" required autofocus>
        <label for="account-new-password">{{ t('newPassword') }}</label>
        <input id="account-new-password" v-model="newPassword" type="password" autocomplete="new-password" minlength="12" maxlength="128" required
          aria-describedby="change-password-length">
        <p id="change-password-length" class="password-hint">{{ t('passwordLength') }}</p>
        <div class="password-dialog-actions">
          <button type="button" class="button" :disabled="busy" @click="closePasswordDialog">{{ t('cancel') }}</button>
          <button type="submit" class="button button-primary" :disabled="busy">{{ t('save') }}</button>
        </div>
      </form>
    </dialog>
    <h1 v-if="!session">{{ t('admin') }}</h1>
    <h1 v-else class="sr-only">{{ activePage.module === 'payments' ? 'Abonos' : t(activePage.label) }}</h1>
    <ActionNotice v-if="changeComplete" code="passwordSaved">{{ t('passwordSaved') }}</ActionNotice>
    <ActionNotice v-if="error" :code="error">{{ t(error) }}</ActionNotice>
    <div v-if="!session" class="info-panel access-card">
      <form v-if="recovery" class="space-y-3" @submit.prevent="requestReset">
        <label for="recovery-email">{{ t('email') }}</label>
        <input id="recovery-email" v-model="email" type="email" autocomplete="email" required maxlength="254">
        <button type="submit" class="button button-primary" :disabled="busy">{{ t('sendReset') }}</button>
        <ActionNotice v-if="recoverySent" code="resetAccepted">{{ t('resetAccepted') }}</ActionNotice>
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
    <section v-else-if="session && activePage.module === 'payments'" class="workspace-section">
      <PaymentsPanel :pastoral="session.rol === 'pastoral'" @session-ended="endSession" />
    </section>
    <section v-else-if="session && activePage.module === 'imports'" class="workspace-section">
      <ImportsPanel @session-ended="endSession" />
    </section>
    <section v-else-if="session && activePage.module === 'minors'" class="workspace-section">
      <MinorAuthorization :date-time="dateTime" @session-ended="endSession" />
    </section>
    <section v-else-if="session && activePage.module === 'technical'" class="workspace-section">
      <TechnicalPanel :date-time="dateTime" :active-tab="activePage.tab"
        @session-ended="endSession" @institution-changed="emit('institution-changed')" />
    </section>
    <section v-else-if="session && activePage.module === 'pastoral'" class="workspace-section">
      <PastoralPanel :account-id="session.id" :date-time="dateTime" :active-tab="activePage.tab"
        @session-ended="endSession"
        @institution-changed="emit('institution-changed')" />
    </section>
  </main>
  </div>
</template>
