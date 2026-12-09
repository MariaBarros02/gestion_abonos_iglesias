<script setup>
import { onMounted, ref } from 'vue'

import { language, t } from './i18n.js'
import ActionNotice from './ActionNotice.vue'

defineProps({ accountId: { type: Number, required: true } })

const emit = defineEmits(['session-ended'])
const accounts = ref([])
const next = ref(null)
const offset = ref(0)
const pageSize = 10
const pending = ref(false)
const notice = ref('')
const documento = ref('')
const correo = ref('')
const cargo = ref('')
const search = ref('')
const appliedSearch = ref('')
const selected = ref(null)
const stateOptions = {
  activo: ['activo', 'suspendido', 'desactivado'],
  suspendido: ['suspendido', 'activo', 'desactivado'],
  pendiente: ['pendiente', 'desactivado'],
  desactivado: ['desactivado'],
}
const states = { pendiente: 'pending', activo: 'active', suspendido: 'suspended', desactivado: 'disabled' }
const labels = {
  persona_no_encontrada: 'personMissing',
  cuenta_existente: 'accountExists',
  correo_no_configurado: 'mailUnavailable',
  destinatario_no_permitido: 'mailUnavailable',
  estado_no_permitido: 'invalidAccountState',
  ultimo_pastoral: 'lastPastoral',
  rol_inmutable: 'accountRoleFixed',
}

async function load(target = 0, applySearch = false) {
  pending.value = true
  if (applySearch) appliedSearch.value = search.value
  try {
    const response = await fetch(`/api/v1/admin/usuarios?limite=${pageSize}&offset=${target}&q=${encodeURIComponent(appliedSearch.value)}`)
    if (response.status === 401 || response.status === 403) emit('session-ended')
    if (!response.ok) throw new Error('users')
    const page = await response.json()
    accounts.value = page.items
    next.value = page.siguiente_offset
    offset.value = target
    selected.value = null
  } catch {
    notice.value = 'failedContent'
  } finally {
    pending.value = false
  }
}

async function send(accountId = null) {
  pending.value = true
  notice.value = ''
  const payload = accountId
    ? { idioma: language.value }
    : { idioma: language.value, documento: documento.value, correo: correo.value, cargo: cargo.value || null }
  try {
    const path = accountId ? `/api/v1/admin/usuarios/${accountId}/invitacion` : '/api/v1/admin/usuarios'
    const response = await fetch(path, {
      method: 'POST',
      headers: { 'X-Abonos-Request': '1', 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    })
    if (response.status === 401 || response.status === 403) emit('session-ended')
    if (!response.ok) {
      const result = await response.json()
      notice.value = labels[result.detail] || 'sessionFailed'
      return
    }
    notice.value = 'inviteAccepted'
    if (!accountId) {
      documento.value = correo.value = cargo.value = ''
      await load(0)
    }
  } catch {
    notice.value = 'sessionFailed'
  } finally {
    pending.value = false
  }
}

function startEdit(account) {
  selected.value = { ...account, originalState: account.estado, motivo: '' }
  notice.value = ''
}

async function saveAccount() {
  pending.value = true
  notice.value = ''
  try {
    const { id, correo, cargo, rol, estado, motivo } = selected.value
    const response = await fetch(`/api/v1/admin/usuarios/${id}`, {
      method: 'PATCH',
      headers: { 'X-Abonos-Request': '1', 'Content-Type': 'application/json' },
      body: JSON.stringify({ correo, cargo: cargo || null, rol, estado: estado === 'pendiente' ? null : estado, motivo }),
    })
    if (response.status === 401 || response.status === 403) emit('session-ended')
    if (!response.ok) {
      const error = await response.json()
      notice.value = labels[error.detail] || 'sessionFailed'
      return
    }
    selected.value = null
    notice.value = 'saved'
    await load(offset.value)
  } catch {
    notice.value = 'sessionFailed'
  } finally {
    pending.value = false
  }
}

onMounted(() => load(0))
</script>

<template>
  <form class="info-panel access-card space-y-3" @submit.prevent="send()">
    <div class="grid gap-4 sm:grid-cols-2">
      <div><label for="account-document">{{ t('document') }}</label>
        <input id="account-document" v-model.trim="documento" maxlength="80" required></div>
      <div><label for="account-email">{{ t('email') }}</label>
        <input id="account-email" v-model.trim="correo" type="email" maxlength="254" required></div>
      <div><label for="account-position">{{ t('position') }}</label>
        <input id="account-position" v-model.trim="cargo" maxlength="120"></div>

    </div>
    <button class="button button-primary" type="submit" :disabled="pending">{{ t('inviteOperator') }}</button>
  </form>
  <form class="info-panel access-card flex flex-wrap items-end gap-3" @submit.prevent="load(0, true)">
    <label>{{ t('searchAccounts') }} <input v-model.trim="search" maxlength="120" type="search"></label>
    <button class="button button-primary" type="submit" :disabled="pending">{{ t('search') }}</button>
    <a class="button text-button" :href="`/api/v1/admin/usuarios/exportacion?q=${encodeURIComponent(appliedSearch)}&idioma=${language}`">{{ t('exportAccounts') }}</a>
  </form>
  <ActionNotice v-if="notice" :code="notice">{{ t(notice) }}</ActionNotice>
  <p v-if="!pending && !accounts.length">{{ t('noAdminItems') }}</p>
  <section v-if="accounts.length" class="info-panel access-card account-list" :aria-label="t('accountsTitle')" :aria-busy="pending">
    <h3>{{ t('accountsTitle') }}</h3>
    <div class="account-table-scroll">
      <table class="account-table">
        <thead><tr><th scope="col">{{ t('user') }}</th><th scope="col">{{ t('role') }}</th><th scope="col">{{ t('recordState') }}</th><th scope="col">{{ t('action') }}</th></tr></thead>
        <tbody>
          <tr v-for="account in accounts" :key="account.id">
            <td><strong>{{ account.nombre }}</strong><small>{{ account.correo }}<template v-if="account.cargo"> · {{ account.cargo }}</template></small></td>
            <td>{{ t(account.rol) }}</td>
            <td><span class="account-status" :class="`account-status--${account.estado}`">{{ t(states[account.estado]) }}</span></td>
            <td class="account-actions">
              <button v-if="account.rol !== 'tecnico'" class="text-button" type="button" :disabled="pending" @click="startEdit(account)">{{ t('edit') }}</button>
              <button v-if="account.rol === 'operador' && account.estado === 'pendiente'" class="text-button" type="button" :disabled="pending" @click="send(account.id)">{{ t('resendInvite') }}</button>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    <form v-if="selected" class="account-edit space-y-3" @submit.prevent="saveAccount">
        <h4>{{ t('edit') }} · {{ selected.nombre }}</h4>
        <div class="grid gap-3 sm:grid-cols-2">
          <label>{{ t('email') }} <input v-model.trim="selected.correo" :readonly="selected.rol === 'pastoral' && selected.id !== accountId" type="email" required maxlength="254"></label>
          <label>{{ t('position') }} <input v-model.trim="selected.cargo" maxlength="120"></label>
          <label>{{ t('recordState') }} <select v-model="selected.estado" class="language-select">
            <option v-for="state in stateOptions[selected.originalState]" :key="state" :value="state">{{ t(states[state]) }}</option>
          </select></label>
        </div>
        <label v-if="selected.estado !== selected.originalState">{{ t('reason') }}
          <input v-model.trim="selected.motivo" required maxlength="1000">
        </label>
        <button class="button button-primary" type="submit" :disabled="pending">{{ t('save') }}</button>
        <button class="text-button ms-3" type="button" :disabled="pending" @click="selected = null">{{ t('cancel') }}</button>
    </form>
    <nav class="account-pagination" :aria-label="t('pagination')">
      <button type="button" class="button" :disabled="pending || offset === 0" @click="load(Math.max(0, offset - pageSize))">{{ t('previousPage') }}</button>
      <span aria-live="polite">{{ t('page') }} {{ Math.floor(offset / pageSize) + 1 }}</span>
      <button type="button" class="button" :disabled="pending || next === null" @click="load(next)">{{ t('nextPage') }}</button>
    </nav>
  </section>
</template>
