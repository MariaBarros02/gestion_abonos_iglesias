<script setup>
import { computed, onBeforeUnmount, onMounted, reactive, ref } from 'vue'

import ActionNotice from './ActionNotice.vue'
import DataTable from './DataTable.vue'
import { t } from './i18n.js'

const props = defineProps({ dateTime: { type: Intl.DateTimeFormat, required: true } })
const emit = defineEmits(['session-ended'])
const filters = reactive({ desde: '', hasta: '', usuario: '', accion: '', origen: '' })
const applied = ref('')
const actions = ref([])
const rows = ref([])
const offset = ref(0)
const next = ref(null)
const total = ref(null)
const pageSize = 10
const busy = ref(false)
const notice = ref('')
let controller
const columns = computed(() => [
  { key: 'fecha', label: t('date'), class: 'audit-date-column' }, { key: 'usuario', label: t('auditUser') },
  { key: 'accion', label: t('auditAction') }, { key: 'origen', label: t('origin') },
  { key: 'resultado', label: t('result') }, { key: 'details', label: t('auditDetails') },
])
const hasFilters = computed(() => Object.values(filters).some(Boolean))
const actionNames = {
  iniciar_sesion: 'openSession', cerrar_sesion: 'closeSession', cambiar_publicacion: 'changedPublication', publicar_politica: 'policyPublished',
}
function actionLabel(value) {
  const label = actionNames[value] ? t(actionNames[value]) : String(value || '').replaceAll('_', ' ')
  return label ? label[0].toLocaleUpperCase() + label.slice(1) : label
}
const auditDate = computed(() => new Intl.DateTimeFormat(props.dateTime.resolvedOptions().locale, {
  day: '2-digit', month: '2-digit', year: 'numeric', timeZone: props.dateTime.resolvedOptions().timeZone,
}))
const auditTime = computed(() => new Intl.DateTimeFormat(props.dateTime.resolvedOptions().locale, {
  hour: 'numeric', minute: '2-digit', timeZone: props.dateTime.resolvedOptions().timeZone,
}))

async function loadActions() {
  try {
    const response = await fetch('/api/v1/admin/auditoria/acciones')
    if (response.status === 401 || response.status === 403) emit('session-ended')
    if (!response.ok) throw new Error('actions')
    actions.value = await response.json()
  } catch { notice.value = 'failedContent' }
}

async function load(target = 0) {
  controller?.abort()
  const current = new AbortController()
  controller = current
  busy.value = true
  notice.value = ''
  try {
    const params = new URLSearchParams(applied.value)
    params.set('limite', String(pageSize))
    params.set('offset', String(target))
    const response = await fetch(`/api/v1/admin/auditoria?${params}`, { signal: current.signal })
    if (response.status === 401 || response.status === 403) emit('session-ended')
    if (!response.ok) throw new Error('audit')
    const page = await response.json()
    if (target > 0 && typeof page.total === 'number' && target >= page.total) return load(Math.max(0, Math.ceil(page.total / pageSize) - 1) * pageSize)
    rows.value = page.items
    total.value = page.total
    offset.value = target
    next.value = page.siguiente_offset
  } catch (error) {
    if (error.name !== 'AbortError') notice.value = 'failedContent'
  } finally {
    if (!current.signal.aborted) busy.value = false
  }
}

function applyFilters() {
  if (filters.desde && filters.hasta && filters.desde > filters.hasta) {
    notice.value = 'invalidDateRange'
    return
  }
  applied.value = new URLSearchParams(Object.entries(filters).filter(([, value]) => value !== '').map(([key, value]) => [key, value.trim()])).toString()
  void load(0)
}

function clearFilters() {
  for (const key of Object.keys(filters)) filters[key] = ''
  applyFilters()
}

onMounted(() => { void loadActions(); void load() })
onBeforeUnmount(() => controller?.abort())
</script>

<template>
  <div class="space-y-4">
    <ActionNotice v-if="notice" :code="notice">{{ t(notice) }}</ActionNotice>
    <form class="info-panel access-card audit-filter-card" @submit.prevent="applyFilters">
      <div class="audit-filter-grid">
        <label>{{ t('auditFrom') }} <input v-model="filters.desde" type="date"></label>
        <label>{{ t('auditTo') }} <input v-model="filters.hasta" type="date"></label>
        <label>{{ t('auditUser') }} <input v-model.trim="filters.usuario" type="search" maxlength="120" :placeholder="t('auditUserHint')"></label>
        <label>{{ t('auditAction') }} <select v-model="filters.accion" class="language-select">
          <option value="">{{ t('anyFilter') }}</option>
          <option v-for="item in actions" :key="item" :value="item">{{ actionLabel(item) }}</option>
        </select></label>
        <label>{{ t('origin') }} <input v-model.trim="filters.origen" type="search" maxlength="120"></label>
      </div>
      <div class="member-filter-actions">
        <button class="button button-primary" type="submit" :disabled="busy">{{ t('search') }}</button>
        <button class="button button-secondary" type="button" :disabled="busy || !hasFilters" @click="clearFilters">{{ t('clearFilters') }}</button>
      </div>
    </form>
    <section class="info-panel access-card member-table-panel" :aria-label="t('audit')" :aria-busy="busy">
      <DataTable :columns="columns" :rows="rows" :offset="offset" :next="next" :total="total" :page-size="pageSize" :busy="busy" :pagination-label="t('auditPagination')" @page="load">
        <template #fecha="{ row }"><time class="audit-date" :datetime="row.fecha"><strong>{{ auditDate.format(new Date(row.fecha)) }}</strong><small>{{ auditTime.format(new Date(row.fecha)) }}</small></time></template>
        <template #usuario="{ row }"><strong>{{ row.actor_nombre || (row.actor_id ?? t('system')) }}</strong><small>{{ t(row.rol) }}</small></template>
        <template #accion="{ row }">{{ actionLabel(row.accion) }}</template>
        <template #resultado="{ row }"><span class="account-status" :class="row.resultado === 'exito' ? 'account-status--activo' : ''">{{ row.resultado === 'exito' ? t('success') : row.resultado }}</span></template>
        <template #details="{ row }"><details class="audit-details">
          <summary>{{ t('auditDetails') }}</summary>
          <dl>
            <div><dt>{{ t('module') }}</dt><dd>{{ row.modulo }}</dd></div>
            <div v-if="row.motivo"><dt>{{ t('reason') }}</dt><dd>{{ row.motivo }}</dd></div>
            <div v-if="row.antes"><dt>{{ t('previous') }}</dt><dd><pre>{{ JSON.stringify(row.antes, null, 2) }}</pre></dd></div>
            <div v-if="row.despues"><dt>{{ t('after') }}</dt><dd><pre>{{ JSON.stringify(row.despues, null, 2) }}</pre></dd></div>
            <div><dt>{{ t('correlation') }}</dt><dd>{{ row.correlacion }}</dd></div>
          </dl>
        </details></template>
      </DataTable>
    </section>
  </div>
</template>
