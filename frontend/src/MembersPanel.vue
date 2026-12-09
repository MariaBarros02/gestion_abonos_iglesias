<script setup>
import { computed, onMounted, reactive, ref } from 'vue'

import { language, t } from './i18n.js'
import ActionNotice from './ActionNotice.vue'

const props = defineProps({ pastoral: Boolean })
const emit = defineEmits(['session-ended'])
const endpoint = '/api/v1/admin/integrantes'
const rows = ref([])
const next = ref(0)
const catalogs = ref([])
const policies = ref([])
const busy = ref(false)
const notice = ref('')
const form = ref(null)
const action = ref(null)
const filters = reactive({ q: '', edad_min: '', edad_max: '', mes: '', genero: '', ministerio: '', estado: '' })
const applied = ref('')
const genders = { F: 'female', M: 'male', NR: 'noAnswer' }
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
const ministries = computed(() => catalogs.value.filter((item) => item.tipo === 'ministerio'))
const documentTypes = computed(() => catalogs.value.filter((item) => item.tipo === 'documento'))
const exportUrl = computed(() => {
  const params = new URLSearchParams(applied.value)
  params.set('columnas', selectedColumns.value.join(','))
  params.set('idioma', language.value)
  return `${endpoint}/exportacion?${params}`
})
const hasFilters = computed(() => Object.values(filters).some((value) => value !== ''))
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

async function load(reset = false) {
  const offset = reset ? 0 : next.value
  if (reset) {
    applied.value = new URLSearchParams(Object.entries(filters).filter(([, value]) => value !== '')).toString()
  }
  const page = await request(`${endpoint}?offset=${offset}&${applied.value}`)
  rows.value = reset ? page.items : [...rows.value, ...page.items]
  next.value = page.siguiente_offset
}

function clearFilters() {
  for (const key of Object.keys(filters)) filters[key] = ''
  return run(() => load(true))
}

function start(member = null) {
  action.value = null
  if (member) form.value = { ...member, ministerio_ids: [...member.ministerio_ids] }
  else form.value = {
    id: null, documento: '', nombres: '', apellidos: '', nacimiento: '', telefono: '', correo: '', ingreso: '',
    tipo_documento_id: '', genero: 'NR', ministerio_ids: [], medio: 'presencial', politica_id: policies.value[0]?.id,
  }
}

function save() {
  return run(async () => {
    const { id, ...data } = form.value
    for (const key of ['telefono', 'correo', 'ingreso']) data[key] ||= null
    await request(id ? `${endpoint}/${id}` : endpoint, id ? 'PUT' : 'POST', data)
    form.value = null
    await load(true)
    notice.value = 'saved'
  })
}

function pickAction(member, withdrawal = false) {
  form.value = null
  action.value = { member, withdrawal, estado: '', motivo: '', medio: 'presencial' }
}

function submitAction() {
  return run(async () => {
    const { member, withdrawal, ...data } = action.value
    await request(`${endpoint}/${member.id}/${withdrawal ? 'retirar-consentimiento' : 'estado'}`,
      withdrawal ? 'POST' : 'PATCH', data)
    action.value = null
    await load(true)
    notice.value = 'saved'
  })
}

onMounted(() => run(async () => {
  const [items, versions] = await Promise.all([request(endpoint + '/catalogos'), request('/api/v1/admin/menores/politicas'), load(true)])
  catalogs.value = items
  policies.value = versions
}))
</script>

<template>
  <section class="listing space-y-4" :aria-busy="busy">
    <h2>{{ t('members') }}</h2>
    <button class="button button-primary" type="button" :disabled="busy || !policies.length" @click="start()">{{ t('addMember') }}</button>
    <ActionNotice v-if="!busy && !policies.length" code="currentPolicyRequired">{{ t('currentPolicyRequired') }}</ActionNotice>
    <ActionNotice v-if="notice" :code="notice">{{ t(notice) }}</ActionNotice>
    <form v-if="form" class="info-panel access-card space-y-3" @submit.prevent="save">
      <div class="grid gap-3 sm:grid-cols-2">
        <label>{{ t('identityType') }} <select v-model="form.tipo_documento_id" required class="language-select">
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
      <fieldset v-if="ministries.length">
        <legend>{{ t('ministries') }}</legend>
        <label v-for="item in ministries.filter((entry) => entry.activo || form.ministerio_ids.includes(entry.id))" :key="item.id" class="me-4">
          <input v-model="form.ministerio_ids" type="checkbox" class="w-auto! min-h-0!" :value="item.id"> {{ item.nombre }}
        </label>
      </fieldset>
      <template v-if="!form.id">
        <label>{{ t('method') }} <select v-model="form.medio" class="language-select">
          <option value="presencial">{{ t('inPerson') }}</option><option value="digital">{{ t('digital') }}</option>
        </select></label>
        <label><input type="checkbox" required class="w-auto! min-h-0!"> {{ t('confirmMemberConsent') }} {{ policies[0]?.version }}</label>
      </template>
      <button class="button button-primary" type="submit" :disabled="busy">{{ t('save') }}</button>
      <button class="text-button ms-3" type="button" :disabled="busy" @click="form = null">{{ t('cancel') }}</button>
    </form>

    <form class="info-panel access-card member-filter-card" @submit.prevent="run(() => load(true))">
      <div class="member-filters">
        <label>{{ t('searchMembers') }} <input v-model.trim="filters.q" type="search" maxlength="120"></label>
        <label>{{ t('birthMonth') }} <input v-model="filters.mes" type="number" min="1" max="12"></label>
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
        <div class="member-filter-actions">
          <button class="button button-primary" type="submit" :disabled="busy">{{ t('search') }}</button>
          <button class="button button-secondary" type="button" :disabled="busy || !hasFilters" @click="clearFilters">{{ t('clearFilters') }}</button>
        </div>
      </div>
    </form>
    <section v-if="pastoral" class="info-panel access-card member-export" :aria-label="t('exportMembers')">
      <div class="member-export-header">
        <div>
          <h3>{{ t('exportMembers') }}</h3>
          <p>{{ t(applied ? 'exportFilteredMembers' : 'exportAllMembers') }}</p>
        </div>
        <a v-if="selectedColumns.length" class="button button-primary" :href="exportUrl">{{ t('downloadExcel') }}</a>
        <button v-else class="button button-primary" type="button" disabled>{{ t('downloadExcel') }}</button>
      </div>
      <details class="member-export-options">
        <summary>{{ t('customizeExport') }} · {{ selectedColumns.length }} / {{ Object.keys(fields).length }}</summary>
        <fieldset>
          <legend class="sr-only">{{ t('exportColumns') }}</legend>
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
      </details>
    </section>
    <p v-if="!busy && !rows.length">{{ t('noAdminItems') }}</p>
    <ul class="space-y-3">
      <li v-for="member in rows" :key="member.id" class="listing-card">
        <h3>{{ member.nombres }} {{ member.apellidos }}</h3>
        <p>{{ member.tipo_documento }} · {{ member.documento }} · {{ t(states[member.estado]) }} · {{ t('age') }} {{ member.edad }}</p>
        <p v-if="member.ministerios.length">{{ member.ministerios.join(', ') }}</p>
        <button v-if="member.estado !== 'pendiente'" class="text-button me-4" type="button" :disabled="busy" @click="start(member)">{{ t('edit') }}</button>
        <button v-if="member.estado !== 'pendiente' && (pastoral || member.estado !== 'archivado')" class="text-button me-4"
          type="button" :disabled="busy" @click="pickAction(member)">{{ t('changeMemberState') }}</button>
        <button v-if="pastoral" class="text-button" type="button" :disabled="busy" @click="pickAction(member, true)">{{ t('withdrawConsent') }}</button>
        <form v-if="action?.member.id === member.id" class="access-card space-y-3" @submit.prevent="submitAction">
          <label v-if="action.withdrawal">{{ t('method') }} <select v-model="action.medio" class="language-select">
            <option value="presencial">{{ t('inPerson') }}</option><option value="digital">{{ t('digital') }}</option>
          </select></label>
          <label v-else>{{ t('recordState') }} <select v-model="action.estado" class="language-select" required>
            <option value="" disabled>{{ t('choose') }}</option>
            <option v-for="(label, value) in states" v-show="value !== member.estado && value !== 'pendiente'
              && (value === 'activo' ? pastoral : member.estado !== 'archivado')" :key="value" :value="value">{{ t(label) }}</option>
          </select></label>
          <p v-if="action.withdrawal">{{ t('restrictMemberTreatment') }}</p>
          <label>{{ t('reason') }} <input v-model.trim="action.motivo" maxlength="1000" required></label>
          <button class="button button-primary" type="submit" :disabled="busy">{{ t(action.withdrawal ? 'withdrawConsent' : 'save') }}</button>
          <button class="text-button ms-3" type="button" :disabled="busy" @click="action = null">{{ t('cancel') }}</button>
        </form>
      </li>
    </ul>
    <button v-if="rows.length && next !== null" class="text-button" type="button" :disabled="busy" @click="run(load)">{{ t('more') }}</button>
  </section>
</template>
