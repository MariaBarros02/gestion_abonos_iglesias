<script setup>
import { computed, nextTick, onMounted, reactive, ref } from 'vue'

import { language, t } from './i18n.js'
import ActionNotice from './ActionNotice.vue'
import DataTable from './DataTable.vue'

const props = defineProps({ pastoral: Boolean })
const emit = defineEmits(['session-ended'])
const endpoint = '/api/v1/admin/integrantes'
const rows = ref([])
const next = ref(null)
const total = ref(null)
const offset = ref(0)
const pageSize = 10
const memberDialog = ref(null)
const firstField = ref(null)
const actionDialog = ref(null)
const actionStateField = ref(null)
const catalogs = ref([])
const policies = ref([])
const policiesLoaded = ref(false)
const policyLoadError = ref(false)
const membersLoadError = ref(false)
const busy = ref(false)
const notice = ref('')
const form = ref(null)
const action = ref(null)
const filters = reactive({ q: '', edad_min: '', edad_max: '', mes: '', genero: '', ministerio: '', estado: '' })
const applied = ref('')
const genders = { F: 'female', M: 'male', NR: 'noAnswer' }
const months = computed(() => Array.from({ length: 12 }, (_, index) => ({
  value: String(index + 1),
  label: new Intl.DateTimeFormat(language.value, { month: 'long', timeZone: 'UTC' }).format(new Date(Date.UTC(2024, index, 1))),
})))
const states = { activo: 'active', inactivo: 'inactive', retirado: 'withdrawnMember', archivado: 'archived', pendiente: 'pending' }
const inputs = [
  ['documento', 'identityNumber', 'text'], ['nombres', 'firstNames', 'text'], ['apellidos', 'lastNames', 'text'],
  ['nacimiento', 'birthDate', 'date'], ['telefono', 'phone', 'tel'], ['correo', 'email', 'email'], ['ingreso', 'joiningDate', 'date'],
]
const fields = {
  documento: 'identityNumber', tipo_documento: 'identityType', nombres: 'firstNames', apellidos: 'lastNames', nacimiento: 'birthDate',
  edad: 'age', genero: 'gender', telefono: 'phone', correo: 'email', ingreso: 'joiningDate', estado: 'recordState', ministerios: 'ministries',
}
const selectedColumns = ref(Object.keys(fields))
const exportDialog = ref(null)
const exportError = ref('')
const exporting = ref(false)
const ministries = computed(() => catalogs.value.filter((item) => item.tipo === 'ministerio'))
const documentTypes = computed(() => catalogs.value.filter((item) => item.tipo === 'documento'))
const exportUrl = computed(() => {
  const params = new URLSearchParams(applied.value)
  params.set('columnas', selectedColumns.value.join(','))
  params.set('idioma', language.value)
  return `${endpoint}/exportacion?${params}`
})
async function openExport() {
  exportError.value = ''
  await nextTick()
  exportDialog.value?.showModal()
}
function closeExport() { exportDialog.value?.close() }
async function downloadExport() {
  if (!selectedColumns.value.length || exporting.value) return
  exporting.value = true
  exportError.value = ''
  try {
    const response = await fetch(exportUrl.value)
    if (!response.ok) {
      if ([401, 403].includes(response.status)) emit('session-ended')
      throw new Error('No se pudo generar el Excel. Comprueba los permisos e inténtalo nuevamente.')
    }
    const file = await response.blob()
    const href = URL.createObjectURL(file)
    const link = document.createElement('a')
    link.href = href
    link.download = 'integrantes.xlsx'
    document.body.appendChild(link)
    link.click()
    link.remove()
    setTimeout(() => URL.revokeObjectURL(href), 1000)
    closeExport()
  } catch (error) {
    exportError.value = error.message
  } finally { exporting.value = false }
}
const hasFilters = computed(() => Object.values(filters).some((value) => value !== ''))
const columns = computed(() => [
  { key: 'name', label: t('fullName') }, { key: 'documento', label: t('identityNumber') },
  { key: 'edad', label: t('age') }, { key: 'telefono', label: t('phone') },
  { key: 'ministerios', label: t('ministries') }, { key: 'estado', label: t('recordState') },
  { key: 'actions', label: t('action') },
])
const errors = {
  documento_duplicado: 'duplicateIdentity', catalogo_no_disponible: 'invalidMemberCatalog', fecha_invalida: 'invalidMemberDate',
  validacion_menor_requerida: 'useMinorAuthorization', politica_actual_requerida: 'currentPolicyRequired',
  estado_no_permitido: 'invalidAccountState', intervalo_edad_invalido: 'invalidAgeRange', sin_consentimiento: 'noRecordedConsent',
}

async function request(url, method = 'GET', data) {
  const response = await fetch(url, method === 'GET' ? undefined : {
    method, headers: { 'Content-Type': 'application/json', 'X-Abonos-Request': '1' }, body: JSON.stringify(data),
  })
  if (response.status === 401 || response.status === 403) emit('session-ended')
  if (response.status === 204) return null
  if (!response.ok) {
    const { detail } = await response.json()
    throw new Error(errors[detail] || 'sessionFailed')
  }
  return response.json()
}

async function run(operation) {
  busy.value = true
  notice.value = ''
  try {
    await operation()
  } catch (error) {
    notice.value = Object.values(errors).includes(error.message) ? error.message : 'sessionFailed'
  } finally {
    busy.value = false
  }
}

async function load(target = 0, applyFilters = false) {
  if (applyFilters) {
    applied.value = new URLSearchParams(Object.entries(filters).filter(([, value]) => value !== '')).toString()
  }
  let page
  try {
    page = await request(`${endpoint}?limite=${pageSize}&offset=${target}&${applied.value}`)
    membersLoadError.value = false
  } catch (error) {
    membersLoadError.value = true
    throw error
  }
  if (target > 0 && typeof page.total === 'number' && target >= page.total) return load(Math.max(0, Math.ceil(page.total / pageSize) - 1) * pageSize)
  rows.value = page.items
  total.value = page.total
  next.value = page.siguiente_offset
  offset.value = target
}

function clearFilters() {
  for (const key of Object.keys(filters)) filters[key] = ''
  return run(() => load(0, true))
}

async function start(member = null) {
  action.value = null
  if (member) form.value = { ...member, ministerio_ids: [...member.ministerio_ids] }
  else form.value = {
    id: null, documento: '', nombres: '', apellidos: '', nacimiento: '', telefono: '', correo: '', ingreso: '',
    tipo_documento_id: '', genero: 'NR', ministerio_ids: [], medio: 'presencial', politica_id: policies.value[0]?.id,
  }
  await nextTick()
  memberDialog.value?.showModal()
  firstField.value?.focus()
}

function closeForm() {
  memberDialog.value?.close()
  form.value = null
}

function save() {
  return run(async () => {
    const { id, ...data } = form.value
    for (const key of ['telefono', 'correo', 'ingreso']) data[key] ||= null
    await request(id ? `${endpoint}/${id}` : endpoint, id ? 'PUT' : 'POST', data)
    closeForm()
    await load(offset.value)
    notice.value = 'saved'
  })
}

async function pickAction(member) {
  form.value = null
  notice.value = ''
  action.value = { member, estado: '', motivo: '' }
  await nextTick()
  actionDialog.value?.showModal()
  actionStateField.value?.focus()
}

function closeAction() {
  actionDialog.value?.close()
  action.value = null
}

function submitAction() {
  return run(async () => {
    const { member, ...data } = action.value
    await request(`${endpoint}/${member.id}/estado`, 'PATCH', data)
    closeAction()
    await load(offset.value)
    notice.value = 'saved'
  })
}

onMounted(async () => {
  busy.value = true
  notice.value = ''
  // Estas solicitudes son independientes: un listado fallido no implica que
  // no exista una política de privacidad ni impide mostrar catálogos válidos.
  const [catalogResult, policyResult, membersResult] = await Promise.allSettled([
    request(endpoint + '/catalogos'),
    request('/api/v1/admin/menores/politicas'),
    load(0, true),
  ])
  if (catalogResult.status === 'fulfilled') catalogs.value = catalogResult.value
  else notice.value = 'failedContent'
  if (policyResult.status === 'fulfilled') {
    policies.value = policyResult.value
    policiesLoaded.value = true
  } else {
    policyLoadError.value = true
  }
  if (membersResult.status === 'rejected') membersLoadError.value = true
  busy.value = false
})
</script>

<template>
  <section class="listing space-y-4" :aria-busy="busy">
    <div class="member-heading member-heading--actions-only">
      <div class="member-heading-actions">
        <button class="button button-primary" type="button" :disabled="busy || !policies.length" @click="start()">{{ t('addMember') }}</button>
        <button v-if="pastoral" class="button button-secondary member-export-trigger" type="button" :disabled="busy" @click="openExport"><span aria-hidden="true">↓</span> {{ t('exportMembers') }}</button>
      </div>
    </div>
    <ActionNotice v-if="!busy && policyLoadError" code="failedContent">No se pudo consultar la política de privacidad. Intenta nuevamente.</ActionNotice>
    <ActionNotice v-else-if="!busy && policiesLoaded && !policies.length" code="currentPolicyRequired">{{ t('currentPolicyRequired') }}</ActionNotice>
    <ActionNotice v-if="!busy && membersLoadError" code="failedContent">No se pudo consultar el listado de integrantes. Intenta nuevamente.</ActionNotice>
    <ActionNotice v-if="notice && !membersLoadError" :code="notice">{{ t(notice) }}</ActionNotice>
    <dialog ref="memberDialog" class="member-dialog" @close="form = null" @cancel="form = null">
      <form v-if="form" class="space-y-3 access-card" @submit.prevent="save">
      <div class="member-dialog-heading"><h3>{{ t(form.id ? 'edit' : 'addMember') }}</h3>
        <button type="button" class="button button-secondary" @click="closeForm" :aria-label="t('cancel')">×</button></div>
      <div class="grid gap-3 sm:grid-cols-2">
        <label>{{ t('identityType') }} <select ref="firstField" v-model="form.tipo_documento_id" required class="language-select">
          <option value="" disabled>{{ t('choose') }}</option>
          <option v-for="item in documentTypes.filter((type) => type.activo || type.id === form.tipo_documento_id)"
            :key="item.id" :value="item.id">{{ item.nombre }}</option>
        </select></label>
        <label v-for="[key, name, type] in inputs" :key="key">{{ t(name) }}
          <input v-model="form[key]" :type="type" :maxlength="key === 'correo' ? 254 : 80" :required="!['telefono', 'correo', 'ingreso'].includes(key)">
        </label>
        <label>{{ t('gender') }} <select v-model="form.genero" class="language-select">
          <option v-for="(label, value) in genders" :key="value" :value="value">{{ t(label) }}</option>
        </select></label>
      </div>
      <fieldset v-if="ministries.length" class="member-ministry-fieldset" :disabled="busy">
        <legend>{{ t('ministries') }} <span class="member-ministry-counter" aria-live="polite">({{ form.ministerio_ids.length }})</span></legend>
        <div class="member-ministry-grid">
          <label v-for="item in ministries.filter((entry) => entry.activo || form.ministerio_ids.includes(entry.id))"
            :key="item.id" class="member-ministry-option" :class="{ 'member-ministry-option--selected': form.ministerio_ids.includes(item.id) }">
            <input v-model="form.ministerio_ids" type="checkbox" :value="item.id">
            <span>{{ item.nombre }}</span>
          </label>
        </div>
      </fieldset>
      <template v-if="!form.id">
        <label>{{ t('method') }} <select v-model="form.medio" class="language-select">
          <option value="presencial">{{ t('inPerson') }}</option><option value="digital">{{ t('digital') }}</option>
        </select></label>
        <label><input type="checkbox" required class="w-auto! min-h-0!"> {{ t('confirmMemberConsent') }} {{ policies[0]?.version }}</label>
      </template>
      <button class="button button-primary" type="submit" :disabled="busy">{{ t('save') }}</button>
      <button class="text-button ms-3" type="button" :disabled="busy" @click="closeForm">{{ t('cancel') }}</button>
      </form>
    </dialog>

    <form class="info-panel access-card member-filter-card" @submit.prevent="run(() => load(0, true))">
      <div class="member-filters">
        <label>{{ t('searchMembers') }} <input v-model.trim="filters.q" type="search" maxlength="120"></label>
        <label>{{ t('birthMonth') }} <select v-model="filters.mes" class="language-select">
          <option value="">{{ t('anyFilter') }}</option>
          <option v-for="month in months" :key="month.value" :value="month.value">{{ month.label }}</option>
        </select></label>
        <label>{{ t('minimumAge') }} <input v-model="filters.edad_min" type="number" min="0" max="150"></label>
        <label>{{ t('maximumAge') }} <input v-model="filters.edad_max" type="number" min="0" max="150"></label>
        <label>{{ t('gender') }} <select v-model="filters.genero" class="language-select"><option value="">{{ t('anyFilter') }}</option>
          <option v-for="(label, value) in genders" :key="value" :value="value">{{ t(label) }}</option>
        </select></label>
        <label>{{ t('recordState') }} <select v-model="filters.estado" class="language-select"><option value="">{{ t('anyFilter') }}</option>
          <option v-for="(label, value) in states" :key="value" :value="value">{{ t(label) }}</option>
        </select></label>
        <label>{{ t('ministries') }} <select v-model="filters.ministerio" class="language-select"><option value="">{{ t('anyFilter') }}</option>
          <option v-for="item in ministries" :key="item.id" :value="item.id">{{ item.nombre }}</option>
        </select></label>
      </div>
      <div class="member-filter-actions">
          <button class="button button-primary" type="submit" :disabled="busy">{{ t('search') }}</button>
          <button class="button button-secondary" type="button" :disabled="busy || !hasFilters" @click="clearFilters">{{ t('clearFilters') }}</button>
      </div>
    </form>
    <dialog v-if="pastoral" ref="exportDialog" class="member-dialog member-export-dialog" aria-labelledby="members-export-heading" @close="exportError = ''">
      <div class="access-card member-export-modal-content">
        <div class="member-dialog-heading">
          <div><h3 id="members-export-heading">{{ t('exportMembers') }}</h3>
            <p class="member-export-hint">{{ t(applied ? 'exportFilteredMembers' : 'exportAllMembers') }}</p></div>
          <button type="button" class="button button-secondary" :aria-label="t('cancel')" @click="closeExport">×</button>
        </div>
        <div class="member-export-options">
          <fieldset>
            <legend>{{ t('exportColumns') }} · {{ selectedColumns.length }} / {{ Object.keys(fields).length }}</legend>
            <div class="member-export-toolbar">
              <button type="button" class="text-button" @click="selectedColumns = Object.keys(fields)">{{ t('selectAllColumns') }}</button>
              <button type="button" class="text-button" @click="selectedColumns = []">{{ t('clearColumns') }}</button>
            </div>
            <div class="member-export-columns">
              <label v-for="(label, key) in fields" :key="key">
                <input v-model="selectedColumns" type="checkbox" :value="key"> {{ t(label) }}
              </label>
            </div>
          </fieldset>
        </div>
        <p v-if="exportError" class="member-export-error" role="alert">{{ exportError }}</p>
        <div class="member-export-footer">
          <button type="button" class="button button-secondary" :disabled="exporting" @click="closeExport">{{ t('cancel') }}</button>
          <button type="button" class="button button-primary" :disabled="exporting || !selectedColumns.length" @click="downloadExport">
            <span aria-hidden="true">↓</span> {{ exporting ? t('loading') : t('downloadExcel') }}
          </button>
        </div>
      </div>
    </dialog>
    <section class="info-panel access-card member-table-panel" :aria-label="t('members')">
      <DataTable :columns="columns" :rows="rows" :offset="offset" :next="next" :total="total" :page-size="pageSize" :busy="busy" @page="(target) => run(() => load(target))">
        <template #name="{ row }"><strong>{{ row.nombres }} {{ row.apellidos }}</strong></template>
        <template #ministerios="{ row }">{{ row.ministerios?.join(', ') || '—' }}</template>
        <template #estado="{ row }"><span class="account-status" :class="`account-status--${row.estado}`">{{ t(states[row.estado]) }}</span></template>
        <template #actions="{ row }"><div class="member-row-actions">
          <button v-if="row.estado !== 'pendiente'" class="button button-primary" type="button" :disabled="busy" @click="start(row)">{{ t('edit') }}</button>
          <button v-if="row.estado !== 'pendiente' && (pastoral || row.estado !== 'archivado')" class="button button-secondary"
            type="button" :disabled="busy" @click="pickAction(row)">{{ t('changeMemberState') }}</button>
        </div>
        </template>
      </DataTable>
      <dialog ref="actionDialog" class="member-dialog member-action-dialog" aria-labelledby="member-state-title"
        @close="action = null" @cancel="busy && $event.preventDefault()">
        <form v-if="action" class="access-card space-y-3" @submit.prevent="submitAction">
          <div class="member-dialog-heading">
            <h3 id="member-state-title">{{ t('changeMemberState') }}</h3>
            <button type="button" class="button button-secondary" :disabled="busy" :aria-label="t('cancel')" @click="closeAction">×</button>
          </div>
          <p><strong>{{ action.member.nombres }} {{ action.member.apellidos }}</strong></p>
          <ActionNotice v-if="notice" :code="notice" inline>{{ t(notice) }}</ActionNotice>
          <label>{{ t('recordState') }} <select ref="actionStateField" v-model="action.estado" class="language-select" required>
            <option value="" disabled>{{ t('choose') }}</option>
            <option v-for="(label, value) in states" v-show="value !== action.member.estado && value !== 'pendiente'
              && (value === 'activo' ? pastoral : action.member.estado !== 'archivado')" :key="value" :value="value">{{ t(label) }}</option>
          </select></label>
          <label>{{ t('reason') }} <input v-model.trim="action.motivo" maxlength="1000" required></label>
          <div class="member-dialog-actions">
            <button class="button button-secondary" type="button" :disabled="busy" @click="closeAction">{{ t('cancel') }}</button>
            <button class="button button-primary" type="submit" :disabled="busy">{{ t('save') }}</button>
          </div>
        </form>
      </dialog>
    </section>
  </section>
</template>
