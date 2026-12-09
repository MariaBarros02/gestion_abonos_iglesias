<script setup>
import { nextTick, onMounted, reactive, ref } from 'vue'

import { language, t } from './i18n.js'
import ActionNotice from './ActionNotice.vue'

const emit = defineEmits(['session-ended'])
const endpoint = '/api/v1/tecnico/pastoral'
const form = reactive({ documento: '', correo: '', cargo: '' })
const emptyPerson = () => ({ tipo_documento_id: '', nombres: '', apellidos: '', nacimiento: '', genero: 'NR' })
const person = reactive(emptyPerson())
const useExisting = ref(false)
const types = ref([])
const accounts = ref([])
const offset = ref(0)
const next = ref(null)
const pageSize = 10
const busy = ref(false)
const ready = ref(false)
const notice = ref('')
const managementNotice = ref('')
const selected = ref(null)
const action = ref('recuperar')
const reason = ref('')
const managementAction = ref(null)
const errors = {
  persona_no_encontrada: 'personMissing',
  cuenta_existente: 'accountExists',
  fecha_nacimiento_invalida: 'invalidBirthDate',
  tipo_documento_inactivo: 'activeDocumentRequired',
  persona_ya_registrada: 'useRegisteredPerson',
  cuenta_no_disponible: 'invitationUnavailable',
  correo_no_configurado: 'mailUnavailable',
  destinatario_no_permitido: 'mailUnavailable',
  pastoral_no_recuperable: 'pastoralUnavailable',
  opcion_no_disponible: 'pastoralUnavailable',
}
const states = { pendiente: 'pending', activo: 'active', suspendido: 'suspended', desactivado: 'disabled' }

async function request(url, payload) {
  const options = payload && {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'X-Abonos-Request': '1' },
    body: JSON.stringify(payload),
  }
  const response = await fetch(url, options)
  if (response.status === 401) emit('session-ended')
  const data = await response.json()
  if (!response.ok) throw new Error(errors[data.detail] || 'sessionFailed')
  return data
}

async function run(operation, feedback = notice) {
  busy.value = true
  feedback.value = ''
  try {
    await operation()
  } catch (error) {
    feedback.value = Object.values(errors).includes(error.message) ? error.message : 'sessionFailed'
  } finally {
    busy.value = false
  }
}

async function loadAccounts(target = 0, keepSelection = false) {
  const result = await request(`${endpoint}/cuentas?limite=${pageSize}&offset=${target}`)
  accounts.value = result.items
  next.value = result.siguiente_offset
  offset.value = target
  if (!keepSelection) selected.value = null
}

function load() {
  return run(async () => {
    const [catalog] = await Promise.all([request('/api/v1/admin/catalogos/tipos-documento'), loadAccounts()])
    types.value = catalog.filter((type) => type.activo)
    ready.value = true
  })
}

function invite() {
  return run(async () => {
    await request(`${endpoint}/cuentas`, { ...form, idioma: language.value, persona: useExisting.value ? null : { ...person } })
    Object.assign(form, { documento: '', correo: '', cargo: '' })
    Object.assign(person, emptyPerson())
    await loadAccounts()
    notice.value = 'inviteAccepted'
  })
}

async function selectAccount(account) {
  selected.value = { ...account }
  action.value = 'recuperar'
  reason.value = ''
  managementNotice.value = ''
  await nextTick()
  managementAction.value?.scrollIntoView({ behavior: 'smooth', block: 'center' })
  managementAction.value?.focus({ preventScroll: true })
}

function changePastoral() {
  return run(async () => {
    const result = await request(endpoint, {
      id: selected.value.id, accion: action.value, motivo: reason.value, idioma: language.value,
    })
    selected.value.estado = result.estado
    action.value = 'recuperar'
    reason.value = ''
    await loadAccounts(offset.value, true)
    managementNotice.value = result.estado === 'pendiente' ? 'pastoralLinkSent' : 'pastoralDisabled'
  }, managementNotice)
}

onMounted(load)
</script>

<template>
  <section class="info-panel access-card space-y-4" :aria-busy="busy">
    <h3>{{ t('createPastoral') }}</h3>
    <ActionNotice v-if="notice" :code="notice">{{ t(notice) }}</ActionNotice>
    <p v-else-if="busy" role="status">{{ t('loading') }}</p>
    <button v-if="!ready && !busy" type="button" class="text-button" @click="load">{{ t('retry') }}</button>
    <form v-if="ready" class="space-y-3" @submit.prevent="invite">
      <label>
        <input v-model="useExisting" class="w-auto! min-h-0!" type="checkbox"> {{ t('useExistingPerson') }}
      </label>
      <div class="grid gap-3 sm:grid-cols-2">
        <template v-if="!useExisting">
          <label>{{ t('firstNames') }} <input v-model.trim="person.nombres" maxlength="80" required></label>
          <label>{{ t('lastNames') }} <input v-model.trim="person.apellidos" maxlength="80" required></label>
          <label>{{ t('birthDate') }} <input v-model="person.nacimiento" type="date" required></label>
          <div>
            <label for="pastoral-gender">{{ t('gender') }}</label>
            <select id="pastoral-gender" v-model="person.genero" class="language-select">
              <option value="F">{{ t('female') }}</option>
              <option value="M">{{ t('male') }}</option>
              <option value="NR">{{ t('noAnswer') }}</option>
            </select>
          </div>
          <div>
            <label for="pastoral-document-type">{{ t('identityType') }}</label>
            <select id="pastoral-document-type" v-model="person.tipo_documento_id" class="language-select" required>
              <option value="" disabled>{{ t('choose') }}</option>
              <option v-for="type in types" :key="type.id" :value="type.id">{{ type.nombre }}</option>
            </select>
          </div>
        </template>
        <label :class="{ 'document-full': useExisting }">{{ t('identityNumber') }} <input v-model.trim="form.documento" maxlength="80" required></label>
        <label>{{ t('email') }} <input v-model.trim="form.correo" type="email" maxlength="254" required></label>
        <label>{{ t('position') }} <input v-model.trim="form.cargo" maxlength="120"></label>
      </div>
      <p v-if="!useExisting && !types.length">{{ t('activeDocumentRequired') }}</p>
      <button type="submit" class="button button-primary" :disabled="busy || (!useExisting && !types.length)">
        {{ t('sendInvitation') }}
      </button>
    </form>
  </section>
  <section v-if="ready" class="info-panel access-card account-list" :aria-label="t('accountsTitle')" :aria-busy="busy">
    <h3>{{ t('accountsTitle') }}</h3>
    <div class="account-table-scroll">
      <table class="account-table">
        <thead><tr><th scope="col">{{ t('user') }}</th><th scope="col">{{ t('role') }}</th><th scope="col">{{ t('recordState') }}</th><th scope="col">{{ t('action') }}</th></tr></thead>
        <tbody>
          <tr v-for="account in accounts" :key="account.id" :class="{ 'account-selected': selected?.id === account.id }">
            <td><strong>{{ account.nombre }}</strong><small>{{ account.correo }}</small></td>
            <td>{{ t(account.rol) }}</td>
            <td><span class="account-status" :class="`account-status--${account.estado}`">{{ t(states[account.estado]) }}</span></td>
            <td class="account-actions"><button v-if="account.rol === 'pastoral'" type="button" class="text-button" :disabled="busy"
                :aria-pressed="selected?.id === account.id" @click="selectAccount(account)">{{ t('managePastoral') }}</button>
            </td>
          </tr>
          <tr v-if="!accounts.length"><td colspan="4">{{ t('noAdminItems') }}</td></tr>
        </tbody>
      </table>
    </div>
    <nav class="account-pagination" :aria-label="t('pagination')">
      <button type="button" class="button" :disabled="busy || offset === 0" @click="run(() => loadAccounts(Math.max(0, offset - pageSize)))">{{ t('previousPage') }}</button>
      <span aria-live="polite">{{ t('page') }} {{ Math.floor(offset / pageSize) + 1 }}</span>
      <button type="button" class="button" :disabled="busy || next === null" @click="run(() => loadAccounts(next))">{{ t('nextPage') }}</button>
    </nav>
  </section>
  <section v-if="ready" class="info-panel access-card space-y-3" aria-labelledby="manage-pastoral-title">
    <h3 id="manage-pastoral-title" class="text-xl font-semibold">{{ t('pastoralAccess') }}</h3>
    <ActionNotice v-if="managementNotice" :code="managementNotice">{{ t(managementNotice) }}</ActionNotice>
    <p v-if="!selected">{{ t('selectPastoral') }}</p>
    <form v-else class="space-y-3" @submit.prevent="changePastoral">
      <p><strong>{{ selected.nombre }}</strong> · {{ selected.correo }} · <span class="account-status" :class="`account-status--${selected.estado}`">{{ t(states[selected.estado]) }}</span></p>
      <label for="manage-pastoral-action">{{ t('action') }}</label>
      <select id="manage-pastoral-action" ref="managementAction" v-model="action" class="language-select block">
        <option value="recuperar">{{ t('recoverPastoral') }}</option>
        <option v-if="selected.estado !== 'desactivado'" value="desactivar">{{ t('disablePastoral') }}</option>
      </select>
      <label for="manage-pastoral-reason">{{ t('reason') }}</label>
      <textarea id="manage-pastoral-reason" v-model.trim="reason" rows="3" maxlength="1000" required></textarea>
      <p class="text-sm" v-if="action === 'recuperar'">{{ t('pastoralRecoveryHint') }}</p>
      <p class="text-sm" v-else>{{ t('disablePastoralSessions') }}</p>
      <button class="button button-primary" type="submit" :disabled="busy || !reason.trim()">
        {{ t(action === 'recuperar' ? 'recoverPastoral' : 'disablePastoral') }}
      </button>
    </form>
  </section>
</template>
