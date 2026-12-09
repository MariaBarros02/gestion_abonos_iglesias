<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'

import { language, t } from './i18n.js'
import ActionNotice from './ActionNotice.vue'
import DataTable from './DataTable.vue'

defineProps({ accountId: { type: Number, required: true } })

const emit = defineEmits(['session-ended'])
const accounts = ref([])
const next = ref(null)
const offset = ref(0)
const pageSize = 10
const pending = ref(false)
const notice = ref('')
const documento = ref('')
const personQuery = ref('')
const personLabel = ref('')
const people = ref([])
const peopleOpen = ref(false)
const peopleBusy = ref(false)
const peopleError = ref('')
const activePerson = ref(0)
const personInput = ref(null)
const personPicker = ref(null)
let lookupTimer
let lookupController
const correo = ref('')
const cargo = ref('')
const search = ref('')
const appliedSearch = ref('')
const selected = ref(null)
const editDialog = ref(null)
const editFirstField = ref(null)
const stateOptions = {
  activo: ['activo', 'suspendido', 'desactivado'],
  suspendido: ['suspendido', 'activo', 'desactivado'],
  pendiente: ['pendiente', 'desactivado'],
  desactivado: ['desactivado'],
}
const states = { pendiente: 'pending', activo: 'active', suspendido: 'suspended', desactivado: 'disabled' }
const columns = computed(() => [
  { key: 'user', label: t('user') }, { key: 'role', label: t('role') },
  { key: 'state', label: t('recordState') }, { key: 'actions', label: t('action') },
])
const labels = {
  persona_no_encontrada: 'personMissing',
  cuenta_existente: 'accountExists',
  correo_no_configurado: 'mailUnavailable',
  destinatario_no_permitido: 'mailUnavailable',
  estado_no_permitido: 'invalidAccountState',
  ultimo_pastoral: 'lastPastoral',
  rol_inmutable: 'accountRoleFixed',
}

watch(personQuery, (query) => {
  if (documento.value && query === personLabel.value) return
  documento.value = ''
  clearTimeout(lookupTimer)
  lookupController?.abort()
  people.value = []
  peopleError.value = ''
  activePerson.value = 0
  if (query.trim().length < 2) {
    peopleOpen.value = false
    peopleBusy.value = false
    return
  }
  peopleOpen.value = true
  peopleBusy.value = true
  lookupTimer = setTimeout(async () => {
    const controller = new AbortController()
    lookupController = controller
    try {
      const response = await fetch(`/api/v1/admin/integrantes?limite=10&offset=0&q=${encodeURIComponent(query.trim())}`, { signal: controller.signal })
      if (response.status === 401 || response.status === 403) emit('session-ended')
      if (!response.ok) throw new Error('search')
      const page = await response.json()
      if (!controller.signal.aborted) people.value = page.items
    } catch (error) {
      if (error.name !== 'AbortError') peopleError.value = 'failedContent'
    } finally {
      if (!controller.signal.aborted) peopleBusy.value = false
    }
  }, 250)
})

onBeforeUnmount(() => {
  clearTimeout(lookupTimer)
  lookupController?.abort()
})

function selectPerson(person) {
  clearTimeout(lookupTimer)
  lookupController?.abort()
  peopleBusy.value = false
  documento.value = person.documento
  personLabel.value = `${person.nombres} ${person.apellidos} · ${person.documento}`
  personQuery.value = personLabel.value
  peopleOpen.value = false
  personInput.value?.focus()
}

function handlePersonKey(event) {
  if (event.key === 'Escape') { peopleOpen.value = false; return }
  if (!peopleOpen.value || !people.value.length) return
  if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
    event.preventDefault()
    activePerson.value = (activePerson.value + (event.key === 'ArrowDown' ? 1 : -1) + people.value.length) % people.value.length
  } else if (event.key === 'Enter') {
    event.preventDefault()
    selectPerson(people.value[activePerson.value])
  }
}

function closePeopleOnBlur(event) {
  if (!personPicker.value?.contains(event.relatedTarget)) peopleOpen.value = false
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
  if (!accountId && !documento.value) {
    notice.value = 'selectRegisteredPerson'
    personInput.value?.focus()
    return
  }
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
      personQuery.value = personLabel.value = ''
      people.value = []
      await load(0)
    }
  } catch {
    notice.value = 'sessionFailed'
  } finally {
    pending.value = false
  }
}

async function startEdit(account) {
  selected.value = { ...account, originalState: account.estado, motivo: '' }
  notice.value = ''
  await nextTick()
  editDialog.value?.showModal()
  editFirstField.value?.focus()
}

function closeEdit() {
  editDialog.value?.close()
  selected.value = null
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
    closeEdit()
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
  <form class="info-panel access-card account-invite" @submit.prevent="send()">
    <div class="account-invite-row">
      <div ref="personPicker" class="account-person-picker"><label for="account-document">{{ t('document') }}</label>
        <input id="account-document" ref="personInput" v-model="personQuery" type="search" maxlength="120" required
          role="combobox" aria-autocomplete="list" aria-controls="account-person-options" :aria-expanded="peopleOpen"
          :aria-activedescendant="peopleOpen && people.length ? `account-person-${activePerson}` : undefined"
          autocomplete="off" @keydown="handlePersonKey" @focus="peopleOpen = personQuery.trim().length >= 2 && !documento"
          @blur="closePeopleOnBlur">
        <div v-if="peopleOpen" id="account-person-options" class="account-person-options" role="listbox" :aria-label="t('document')">
          <p v-if="peopleBusy">{{ t('loading') }}</p>
          <p v-else-if="peopleError">{{ t(peopleError) }}</p>
          <p v-else-if="!people.length">{{ t('noPersonMatches') }}</p>
          <button v-for="(person, index) in people" :id="`account-person-${index}`" :key="person.id"
            type="button" role="option" :aria-selected="index === activePerson" :class="{ 'account-person-active': index === activePerson }"
            @mousedown.prevent @click="selectPerson(person)">
            <strong>{{ person.nombres }} {{ person.apellidos }}</strong><small>{{ person.tipo_documento }} · {{ person.documento }}</small>
          </button>
        </div>
      </div>
      <div><label for="account-email">{{ t('email') }}</label>
        <input id="account-email" v-model.trim="correo" type="email" maxlength="254" required></div>
      <div><label for="account-position">{{ t('position') }}</label>
        <input id="account-position" v-model.trim="cargo" maxlength="120"></div>
      <button class="button button-primary" type="submit" :disabled="pending || peopleBusy">{{ t('inviteOperator') }}</button>
    </div>
  </form>
  <form class="info-panel access-card flex flex-wrap items-end gap-3" @submit.prevent="load(0, true)">
    <label>{{ t('searchAccounts') }} <input v-model.trim="search" maxlength="120" type="search"></label>
    <button class="button button-primary" type="submit" :disabled="pending">{{ t('search') }}</button>
  </form>
  <ActionNotice v-if="notice" :code="notice">{{ t(notice) }}</ActionNotice>
  <p v-if="!pending && !accounts.length">{{ t('noAdminItems') }}</p>
  <section v-if="accounts.length" class="info-panel access-card account-list" :aria-label="t('accountsTitle')" :aria-busy="pending">
    <h3>{{ t('accountsTitle') }}</h3>
    <DataTable :columns="columns" :rows="accounts" :offset="offset" :next="next" :page-size="pageSize" :busy="pending" @page="load">
      <template #user="{ row }"><strong>{{ row.nombre }}</strong><small>{{ row.correo }}<template v-if="row.cargo"> · {{ row.cargo }}</template></small></template>
      <template #role="{ row }">{{ t(row.rol) }}</template>
      <template #state="{ row }"><span class="account-status" :class="`account-status--${row.estado}`">{{ t(states[row.estado]) }}</span></template>
      <template #actions="{ row }">
        <div class="account-row-actions">
          <button v-if="row.rol !== 'tecnico'" class="button button-primary" type="button" :disabled="pending" @click="startEdit(row)">{{ t('edit') }}</button>
          <button v-if="row.rol === 'operador' && row.estado === 'pendiente'" class="button button-secondary" type="button" :disabled="pending" @click="send(row.id)">{{ t('resendInvite') }}</button>
        </div>
      </template>
    </DataTable>
    <dialog ref="editDialog" class="member-dialog account-edit-dialog" aria-labelledby="account-edit-title"
      @close="selected = null" @cancel="pending && $event.preventDefault()">
      <form v-if="selected" class="access-card space-y-3" @submit.prevent="saveAccount">
        <div class="member-dialog-heading"><h3 id="account-edit-title">{{ t('edit') }} · {{ selected.nombre }}</h3>
          <button class="button button-secondary" type="button" :disabled="pending" :aria-label="t('cancel')" @click="closeEdit">×</button></div>
        <ActionNotice v-if="notice" :code="notice" inline>{{ t(notice) }}</ActionNotice>
        <div class="grid gap-3 sm:grid-cols-2">
          <label>{{ t('email') }} <input ref="editFirstField" v-model.trim="selected.correo" :readonly="selected.rol === 'pastoral' && selected.id !== accountId" type="email" required maxlength="254"></label>
          <label>{{ t('position') }} <input v-model.trim="selected.cargo" maxlength="120"></label>
          <label>{{ t('recordState') }} <select v-model="selected.estado" class="language-select">
            <option v-for="state in stateOptions[selected.originalState]" :key="state" :value="state">{{ t(states[state]) }}</option>
          </select></label>
        </div>
        <label v-if="selected.estado !== selected.originalState">{{ t('reason') }}
          <input v-model.trim="selected.motivo" required maxlength="1000">
        </label>
        <div class="member-dialog-actions">
          <button class="button button-secondary" type="button" :disabled="pending" @click="closeEdit">{{ t('cancel') }}</button>
          <button class="button button-primary" type="submit" :disabled="pending">{{ t('save') }}</button>
        </div>
      </form>
    </dialog>
  </section>
</template>
