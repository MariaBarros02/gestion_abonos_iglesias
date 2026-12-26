<script setup>
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import ActionNotice from './ActionNotice.vue'
import DataTable from './DataTable.vue'
import { cop, periodOptions, periodRange, shortDate } from './analytics.js'
import { headingFor, humanLabel } from './analyticsLabels.js'

const props = defineProps({ pastoral: Boolean })
const emit = defineEmits(['session-ended'])
const groups = [
  { id: 'financieros', label: 'Financieros', reports: [
    ['recaudacion_periodo','Recaudación por periodo'],
    ['recaudacion_concepto','Recaudación por concepto'],
    ['personas','Compromisos por integrante'], ['pendientes','Saldos pendientes'],
    ['metodos','Métodos de pago'], ['anulaciones','Anulaciones'],
    ['devoluciones','Devoluciones'], ['traslados','Traslados'],
    ['diezmos','Diezmos por mes'],
  ]},
  { id: 'eventos', label: 'Eventos', reports: [
    ['eventos','Eventos'],['inscripciones','Inscripciones'],
  ]},
  { id: 'integrantes', label: 'Integrantes', reports: [
    ['ministerios','Integrantes por ministerio'],['cumpleanos','Cumpleaños'],
    ['estados_integrantes','Estados de integrantes'],['generos','Distribución por género'],
  ]},
  { id: 'operativos', label: 'Operativos', reports: [
    ['operadores','Movimientos por operador'],['importaciones','Importaciones'],
  ]},
]
const category = ref('financieros')
const kind = ref('recaudacion_periodo')
const period = ref('este_mes')
const search = ref('')
const searchPlaceholder = computed(() => ({
  financieros:'Buscar por recaudo o integrante…',eventos:'Buscar por evento o participante…',
  integrantes:'Buscar por integrante o ministerio…',operativos:'Buscar por operador…',
})[category.value] || 'Buscar en los resultados…')
let searchTimer
const zone = ref('America/Bogota')
const institutionalCurrency = ref('COP')
const categories = ref([])
const categoryId = ref('')
const range = ref(periodRange('este_mes'))
const pageOffset = ref(0)
const pageSize = 10
const data = ref({ items: [], total: 0 })
const loading = ref(false)
const downloading = ref(false)
const error = ref('')
const exportDialog = ref(null)
const includeSummary = ref(true)
const downloadCols = ref([])
let requestId = 0
const section = computed(() => groups.find(g => g.id === category.value))
const title = computed(() => section.value?.reports.find(r => r[0] === kind.value)?.[1] || 'Reporte')
const columns = computed(() => Object.keys(data.value.items[0] || { detalle: '' })
  .map(key => ({ key, label: headingFor(key, kind.value),
    class: /monto|neto|compromiso|pendiente|excedente|recibido|devuelto|abonado|importe/i.test(key)
      ? 'analytics-money' : ['evento','recaudo','nombre'].includes(key) ? 'analytics-name' : '' })))
const finance = computed(() => ['recaudacion_periodo','recaudacion_concepto','metodos','anulaciones','devoluciones',
  'traslados','operadores','pendientes','personas','diezmos','finanzas_eventos'].includes(kind.value))
const formatted = computed(() => data.value.items.map((row,index) => ({
  __id: `${pageOffset.value}-${index}`,
  ...Object.fromEntries(Object.entries(row).map(([key,value]) => [key,
    value == null ? '—' : /monto|neto|compromiso|pendiente|excedente|recibido|devuelto|abonado|importe/i.test(key)
      ? cop(value, institutionalCurrency.value) : /fecha|inicio|creado|confirmado/i.test(key)
        ? shortDate(value) : humanLabel(value, key),
  ])),
})))

function changeCategory(value) {
  category.value = value
  kind.value = section.value.reports[0][0]
  pageOffset.value = 0
}
async function load(offset = 0) {
  if (kind.value === 'diezmos' && !categoryId.value) {
    ++requestId
    data.value = { items:[], total:0 }
    loading.value = false
    error.value = 'Selecciona la categoría institucional de diezmos para consultar el reporte.'
    return
  }
  if (!range.value.desde || !range.value.hasta || range.value.desde > range.value.hasta) {
    error.value = 'Selecciona un periodo válido.'
    return
  }
  const current = ++requestId
  if (offset === 0) pageOffset.value = 0
  loading.value = true
  error.value = ''
  try {
    const query = new URLSearchParams({
      tipo:kind.value, desde:range.value.desde,hasta:range.value.hasta,
      limite:String(pageSize),offset:String(offset),q:search.value.trim(),
      ...(kind.value === 'diezmos' ? { categoria_id:String(categoryId.value) } : {}),
    })
    const response = await fetch('/api/v1/admin/reportes?' + query)
    if ([401,403].includes(response.status)) { emit('session-ended'); return }
    if (!response.ok) throw new Error('No fue posible consultar el reporte.')
    const body = await response.json()
    if (current === requestId) {
      data.value = body
      pageOffset.value = offset
    }
  } catch (e) { if (current === requestId) error.value = e.message }
  finally { if (current === requestId) loading.value = false }
}
function beginExport() {
  downloadCols.value = columns.value.filter(c => c.key !== 'detalle').map(c => c.key)
  includeSummary.value = true
  exportDialog.value?.showModal()
}
async function exportExcel() {
  downloading.value = true
  error.value = ''
  try {
    if (!downloadCols.value.length && Number(data.value.total) > 0) throw new Error('Selecciona al menos una columna.')
    const query = new URLSearchParams({
      tipo:kind.value, desde:range.value.desde,hasta:range.value.hasta,
      columnas:downloadCols.value.join(','), resumen:String(includeSummary.value),
      q:search.value.trim(),
      ...(kind.value === 'diezmos' ? { categoria_id:String(categoryId.value) } : {}),
    })
    const response = await fetch('/api/v1/admin/reportes/exportar?' + query, {
      headers: { 'X-Abonos-Request': '1' },
    })
    if ([401,403].includes(response.status)) throw new Error('No tienes permiso para exportar este reporte.')
    if (!response.ok) throw new Error('No se pudo generar el archivo Excel.')
    const blob = await response.blob()
    const url = URL.createObjectURL(blob)
    const anchor = document.createElement('a')
    anchor.href = url
    anchor.download = `reporte-${kind.value}-${range.value.desde}-${range.value.hasta}.xlsx`
    document.body.appendChild(anchor)
    anchor.click()
    anchor.remove()
    URL.revokeObjectURL(url)
    exportDialog.value?.close()
  } catch (e) { error.value = e.message }
  finally { downloading.value = false }
}
watch(period, value => { if (value !== 'personalizado') range.value = periodRange(value, new Date(), zone.value) })
watch([kind, range, categoryId], () => load(0), { deep: true })
watch(search, () => {
  clearTimeout(searchTimer)
  searchTimer = setTimeout(() => load(0), 280)
})
onUnmounted(() => clearTimeout(searchTimer))
onMounted(async () => {
  const params = new URLSearchParams(location.search)
  const from = params.get('desde')
  const until = params.get('hasta')
  const selected = params.get('tipo')
  if (selected && groups.some(g => g.reports.some(r => r[0] === selected))) {
    category.value = groups.find(g => g.reports.some(r => r[0] === selected)).id
    kind.value = selected
  }
  if (from && until && /^\d{4}-\d{2}-\d{2}$/.test(from) && /^\d{4}-\d{2}-\d{2}$/.test(until) && from <= until) {
    period.value = 'personalizado'
    range.value = { desde:from, hasta:until }
  }
  try {
    const response = await fetch('/api/v1/admin/reportes/metadatos')
    if (response.ok) {
      const metadata = await response.json()
      categories.value = metadata.categorias || []
      institutionalCurrency.value = metadata.moneda || 'COP'
      if (metadata.zona && metadata.zona !== zone.value) {
        zone.value = metadata.zona
        if (period.value !== 'personalizado') range.value = periodRange(period.value, new Date(), zone.value)
      }
    }
  } catch { /* la consulta principal mantiene su propio manejo de errores */ }
  await load()
})
</script>

<template>
  <section class="analytics-shell" :aria-busy="loading">
    <header class="analytics-header">
      <div><h2>Reportes</h2><p class="analytics-subtitle">Consultas y análisis de información institucional</p></div>
      <div class="analytics-period"><label for="report-period">Periodo</label>
        <select id="report-period" v-model="period">
          <option v-for="item in periodOptions" :key="item.value" :value="item.value">{{ item.label }}</option>
        </select>
        <button type="button" class="button button-secondary" :disabled="loading" @click="load(0)">Consultar</button>
      </div>
    </header>
    <div v-if="period === 'personalizado'" class="analytics-range">
      <label>Desde <input v-model="range.desde" type="date" :max="range.hasta" /></label>
      <label>Hasta <input v-model="range.hasta" type="date" :min="range.desde" /></label>
    </div>
    <div class="analytics-tabs" role="tablist" aria-label="Categorías de reportes">
      <button v-for="group in groups" :key="group.id" role="tab" type="button"
        :aria-selected="category === group.id" :class="{ selected:category === group.id }"
        @click="changeCategory(group.id)">{{ group.label }}</button>
    </div>
    <div class="analytics-card analytics-report">
      <div class="analytics-report-controls">
        <label for="report-kind">Tipo de reporte
          <select id="report-kind" v-model="kind">
            <option v-for="[id,label] in section.reports" :key="id" :value="id">{{ label }}</option>
          </select>
        </label>
        <label v-if="kind === 'diezmos'" for="report-category">Categoría configurada de diezmos
          <select id="report-category" v-model="categoryId">
            <option value="">Seleccionar categoría</option>
            <option v-for="c in categories" :key="c.id" :value="String(c.id)">{{ c.nombre }}</option>
          </select>
        </label>
        <label for="report-search" class="analytics-search-label">Buscar en el reporte
          <span class="analytics-search-field">
            <svg viewBox="0 0 24 24" aria-hidden="true" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><circle cx="10.8" cy="10.8" r="6.8" /><path d="m16 16 5 5"/></svg>
            <input id="report-search" v-model.trim="search" type="search" maxlength="200"
              :placeholder="searchPlaceholder" autocomplete="off" />
            <button v-if="search" type="button" class="analytics-search-clear" aria-label="Limpiar búsqueda"
              @click="search = ''">×</button>
          </span>
        </label>
        <button v-if="pastoral && finance" class="button button-primary" type="button"
          :disabled="loading || (kind === 'diezmos' && !categoryId)" @click="beginExport">Exportar reporte</button>
      </div>
      <p v-if="kind === 'recaudacion_periodo'" class="analytics-note" role="note">
        <strong>Total recibido:</strong> abonos recibidos válidos, excluidas las anulaciones y antes de devoluciones.
        <strong>Recaudado neto:</strong> total recibido menos devoluciones efectivas; los traslados internos no incrementan ingresos.
      </p>
      <p class="analytics-note">{{ title }} · {{ range.desde }} al {{ range.hasta }}.
        <span v-if="['pendientes','personas','eventos','cupos','ministerios','cumpleanos','estados_integrantes','generos'].includes(kind)">
          Este informe refleja el estado actual y no una reconstrucción histórica del periodo.
        </span>
      </p>
      <ActionNotice v-if="error" code="sessionFailed">{{ error }}</ActionNotice>
      <p v-if="loading" role="status" class="analytics-empty">Consultando información…</p>
      <DataTable :columns="columns" :rows="formatted" row-key="__id"
        :total="data.total" :offset="pageOffset" :page-size="pageSize" :busy="loading"
        empty-label="No se encontraron registros para esta consulta." :hide-single-page-controls="true" @page="load">
        <template #detalle><span>—</span></template>
      </DataTable>
    </div>
    <dialog ref="exportDialog" class="member-dialog events-small-dialog" aria-labelledby="export-report-title">
      <div class="info-panel access-card analytics-export-dialog">
        <h3 id="export-report-title">Exportar reporte</h3>
        <p><strong>{{ title }}</strong> · {{ range.desde }} a {{ range.hasta }}</p>
        <p class="analytics-note">El Excel contendrá todos los registros del reporte, no únicamente la página visible.</p>
        <p v-if="search" class="analytics-note">Búsqueda aplicada: {{ search }}</p>
        <p v-if="kind === 'diezmos'" class="analytics-note">
          Categoría: {{ categories.find(c => String(c.id) === String(categoryId))?.nombre || 'Sin seleccionar' }}
        </p>
        <fieldset class="analytics-export-fields">
          <legend>Columnas que deseas incluir</legend>
          <label v-for="col in columns" :key="col.key">
            <input v-model="downloadCols" type="checkbox" :value="col.key" /> {{ col.label }}
          </label>
        </fieldset>
        <label class="analytics-export-summary">
          <input v-model="includeSummary" type="checkbox" /> Incluir datos de institución, periodo y generación
        </label>
        <div class="member-dialog-actions">
          <button class="button button-secondary" type="button" :disabled="downloading" @click="exportDialog.close()">Cancelar</button>
          <button class="button button-primary" type="button" :disabled="downloading" @click="exportExcel">
            {{ downloading ? 'Generando…' : 'Descargar Excel' }}
          </button>
        </div>
      </div>
    </dialog>
  </section>
</template>
