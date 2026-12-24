<script setup>
import { computed, nextTick, onMounted, reactive, ref } from 'vue'
import { resetViewPosition } from './navigationScroll.js'

const emit = defineEmits(['session-ended'])
const endpoint = '/api/v1/admin/importaciones'
const active = ref('integrantes')
const tabs = [
  { id: 'integrantes', title: 'Integrantes', subtitle: 'Incorpora integrantes nuevos a la comunidad.' },
  { id: 'abonos', title: 'Abonos', subtitle: 'Registra pagos históricos o actuales en recaudos existentes.' },
]
const previews = reactive({ integrantes: null, abonos: null })
const fileNames = reactive({ integrantes: '', abonos: '' })
const files = reactive({ integrantes: null, abonos: null })
const reasons = reactive({ integrantes: {}, abonos: {} })
const busy = ref(false)
const loadingCatalogs = ref(true)
const catalog = ref(null)
const message = ref('')
const messageType = ref('info')
const progress = ref('idle')
const selected = computed(() => tabs.find(tab => tab.id === active.value))
const preview = computed(() => previews[active.value])
const hasErrors = computed(() => Boolean(preview.value?.filas?.some(row => row.errores?.length)))
const needsReview = computed(() => (preview.value?.filas || []).filter(row => row.advertencias?.length))
const ready = computed(() => preview.value && !hasErrors.value &&
  needsReview.value.every(row => (reasons[active.value][row.numero] || '').trim().length >= 5))
const totalWarnings = computed(() => preview.value?.filas?.filter(row => row.advertencias?.length).length || 0)
const fieldLabels = {
  integrantes: {
    tipo_documento: 'Tipo de documento', documento: 'Documento', nombres: 'Nombres',
    apellidos: 'Apellidos', nacimiento: 'Nacimiento', genero: 'Género',
    medio: 'Medio de consentimiento', aceptacion: 'Aceptación', ministerios: 'Ministerios',
  },
  abonos: {
    documento: 'Documento', recaudo_id: 'Recaudo', fecha_recepcion: 'Recepción',
    hora_recepcion: 'Hora', monto: 'Importe', medio_pago: 'Medio de pago',
    sin_cupo: 'Sin cupo', justificacion: 'Justificación',
  },
}
function clearMessage() { message.value = '' }
function inform(text, kind = 'info') {
  message.value = text
  messageType.value = kind
}
async function api(path, opts = {}) {
  const response = await fetch(endpoint + path, {
    ...opts, headers: {
      ...(opts.body ? { 'Content-Type': 'application/json', 'X-Abonos-Request': '1' } : {}),
      ...opts.headers,
    },
  })
  if (response.status === 401 || response.status === 403) emit('session-ended')
  if (!response.ok) {
    let detail
    try { detail = (await response.json()).detail } catch { detail = '' }
    throw new Error(typeof detail === 'string' && detail ? detail : 'No fue posible completar la solicitud.')
  }
  return response.json()
}
async function loadCatalogs() {
  loadingCatalogs.value = true
  try { catalog.value = await api('/catalogos') }
  catch (error) { inform(error.message, 'error') }
  finally { loadingCatalogs.value = false }
}
async function downloadTemplate() {
  clearMessage()
  busy.value = true
  try {
    const response = await fetch(endpoint + '/plantilla/' + active.value)
    if (response.status === 401 || response.status === 403) emit('session-ended')
    if (!response.ok) {
      const body = await response.json().catch(() => null)
      throw new Error(body?.detail || 'No fue posible descargar la plantilla.')
    }
    const blob = await response.blob()
    const url = URL.createObjectURL(blob)
    const link = document.createElement('a')
    link.href = url
    link.download = 'plantilla_' + active.value + '.xlsx'
    document.body.appendChild(link)
    link.click()
    link.remove()
    URL.revokeObjectURL(url)
    inform('Plantilla descargada. Completa únicamente la hoja «Datos» y conserva los encabezados.', 'success')
  } catch (error) { inform(error.message, 'error') }
  finally { busy.value = false }
}
function onFileChange(event) {
  const file = event.target.files?.[0] || null
  // Permitir elegir de nuevo exactamente el mismo archivo después de un error.
  event.target.value = ''
  files[active.value] = file
  fileNames[active.value] = file?.name || ''
  previews[active.value] = null
  reasons[active.value] = {}
  progress.value = 'idle'
  clearMessage()
  if (file && (!file.name.toLowerCase().endsWith('.xlsx') || file.size > 1_500_000)) {
    inform('Selecciona un archivo .xlsx de máximo 1,5 MB.', 'error')
  }
}
function encodeFile(file) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onerror = () => reject(new Error('No se pudo leer el archivo.'))
    reader.onload = () => resolve(String(reader.result || '').split(',')[1] || '')
    reader.readAsDataURL(file)
  })
}
async function previewFile() {
  const type = active.value
  const file = files[type]
  if (!file || !file.name.toLowerCase().endsWith('.xlsx') || file.size > 1_500_000) {
    inform('Selecciona primero un archivo .xlsx válido de máximo 1,5 MB.', 'error')
    return
  }
  busy.value = true
  progress.value = 'validating'
  clearMessage()
  try {
    const result = await api('/' + type + '/vista-previa', {
      method: 'POST',
      body: JSON.stringify({ nombre: file.name, archivo: await encodeFile(file) }),
    })
    previews[type] = result
    reasons[type] = {}
    progress.value = 'preview'
    inform(result.errores
      ? 'El archivo contiene errores. No se han importado registros.'
      : result.advertencias
        ? 'Revisa las advertencias y justifica su aceptación antes de confirmar.'
        : 'Validación completada. Revisa las filas y confirma la importación.', result.errores ? 'error' : 'success')
  } catch (error) {
    previews[type] = null
    reasons[type] = {}
    progress.value = 'idle'
    inform(error.message, 'error')
  } finally { busy.value = false }
}
async function confirmBatch() {
  const type = active.value
  if (!ready.value || busy.value) return
  busy.value = true
  progress.value = 'confirming'
  clearMessage()
  try {
    const result = await api('/lotes/' + previews[type].id + '/confirmar', {
      method: 'POST',
      body: JSON.stringify({ advertencias_aceptadas: reasons[type] }),
    })
    previews[type] = { ...previews[type], estado: 'confirmado', resultado: result }
    progress.value = 'done'
    inform('Importación confirmada: ' + result.filas + ' filas. Los datos se guardaron de forma atómica.', 'success')
  } catch (error) {
    progress.value = 'preview'
    inform(error.message + ' No se aplicaron cambios parciales al lote.', 'error')
  } finally { busy.value = false }
}
function changeTab(next) {
  if (busy.value) return
  if (active.value === next) return
  active.value = next
  clearMessage()
  resetViewPosition({ focusId: null })
}
function onTabKeydown(event, index) {
  if (busy.value || !['ArrowLeft','ArrowRight','Home','End'].includes(event.key)) return
  event.preventDefault()
  const next = event.key === 'Home' ? 0 : event.key === 'End' ? tabs.length - 1
    : (index + (event.key === 'ArrowRight' ? 1 : -1) + tabs.length) % tabs.length
  changeTab(tabs[next].id)
  nextTick(() => document.getElementById('imports-tab-' + tabs[next].id)?.focus())
}
function rowSummary(row) {
  const data = row.datos || {}
  return active.value === 'integrantes'
    ? [data.nombres, data.apellidos].filter(Boolean).join(' ') + ' · ' + (data.documento || '')
    : (data.documento || 'Sin documento') + ' · ' + (data.recaudo_id || 'Sin recaudo') + ' · ' + (data.monto || 'Sin monto')
}
function rowStatus(row) {
  return row.errores?.length ? 'error' : row.advertencias?.length ? 'warning' : 'valid'
}
onMounted(loadCatalogs)
</script>

<template>
  <div class="imports-panel">
    <header class="imports-heading">
      <div>
        <span class="imports-eyebrow">GESTIÓN ADMINISTRATIVA</span>
        <h2>Importaciones</h2>
        <p>Prepara un archivo Excel, revisa los registros y confirma todos los cambios juntos.</p>
      </div>
      <span class="imports-heading-art" aria-hidden="true">↥</span>
    </header>

    <div v-if="message" class="imports-notice" :class="'imports-notice--' + messageType" role="status" aria-live="polite">
      <span aria-hidden="true">{{ messageType === 'error' ? '!' : messageType === 'success' ? '✓' : 'i' }}</span>
      <p>{{ message }}</p>
      <button type="button" aria-label="Cerrar mensaje" @click="clearMessage">×</button>
    </div>

    <div class="imports-tabs" role="tablist" aria-label="Tipo de importación">
      <button v-for="(tab, index) in tabs" :id="'imports-tab-' + tab.id" :key="tab.id"
        type="button" role="tab" :aria-selected="active === tab.id"
        :aria-controls="'imports-section-' + tab.id" :tabindex="active === tab.id ? 0 : -1"
        :disabled="busy" :class="{ 'imports-tab--selected': active === tab.id }"
        @click="changeTab(tab.id)" @keydown="onTabKeydown($event, index)">
        <strong>{{ tab.title }}</strong>
      </button>
    </div>

    <section :id="'imports-section-' + active" role="tabpanel" :aria-labelledby="'imports-tab-' + active"
      class="imports-content">
      <div class="imports-flow-head">
        <div>
          
          <h3>Importar {{ selected.title.toLowerCase() }}</h3>
          <p>{{ selected.subtitle }} El proceso solo añade registros nuevos.</p>
        </div>
        <span class="imports-flow-badge">Excel .xlsx</span>
      </div>

      <div class="imports-steps" aria-label="Etapas del proceso">
        <div><span>01</span><strong>Plantilla</strong></div>
        <div><span>02</span><strong>Validación</strong></div>
        <div><span>03</span><strong>Confirmación</strong></div>
      </div>

      <div class="imports-grid">
        <section class="imports-card" aria-labelledby="imports-template-title">
          <div class="imports-card-heading">
            <span class="imports-icon" aria-hidden="true">↓</span>
            <div><h4 id="imports-template-title">1. Descarga la plantilla</h4>
              <p>Incluye columnas obligatorias, instrucciones, ejemplos ficticios y catálogos disponibles.</p></div>
          </div>
          <button type="button" class="button button-secondary imports-download" :disabled="busy"
            @click="downloadTemplate">
            <span aria-hidden="true">↓</span> Descargar plantilla de {{ selected.title.toLowerCase() }}
          </button>
          <p class="imports-hint">Completa solo la hoja <strong>Datos</strong>. Los ejemplos están en una hoja separada.</p>
        </section>

        <section class="imports-card" aria-labelledby="imports-upload-title">
          <div class="imports-card-heading">
            <span class="imports-icon" aria-hidden="true">↥</span>
            <div><h4 id="imports-upload-title">2. Carga y valida el archivo</h4>
              <p>Antes de confirmar, identificaremos errores y coincidencias que necesitan revisión.</p></div>
          </div>
          <label class="imports-file-drop" :for="'imports-file-' + active">
            <span aria-hidden="true" class="imports-file-icon">▤</span>
            <span>{{ fileNames[active] || 'Seleccionar archivo Excel' }}</span>
            <small>Formato .xlsx · hasta 500 filas · 1,5 MB</small>
            <input :id="'imports-file-' + active" :key="active" type="file"
              accept=".xlsx,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
              :disabled="busy" @change="onFileChange">
          </label>
          <button type="button" class="button button-primary imports-validate" :disabled="busy || !files[active]"
            @click="previewFile">{{ busy && progress === 'validating' ? 'Validando…' : 'Validar y previsualizar' }}</button>
        </section>
      </div>

      <section v-if="preview" class="imports-preview" aria-labelledby="imports-preview-title">
        <div class="imports-preview-header">
          <div>
            <span class="imports-section-overline">LOTE #{{ preview.id }}</span>
            <h4 id="imports-preview-title">3. Revisión de movimientos y registros</h4>
            <p>La secuencia de filas del Excel se conserva. Ninguna fila se guarda hasta confirmar.</p>
          </div>
          <div class="imports-preview-stats">
            <span>{{ preview.filas?.length || 0 }} filas</span>
            <span class="imports-stat-error">{{ preview.errores || 0 }} errores</span>
            <span class="imports-stat-warning">{{ totalWarnings }} advertencias</span>
          </div>
        </div>
        <div class="imports-rows">
          <article v-for="row in preview.filas" :key="row.numero" class="imports-row"
            :class="'imports-row--' + rowStatus(row)">
            <div class="imports-row-main">
              <span class="imports-row-index">Fila {{ row.numero }}</span>
              <div class="imports-row-description">
                <strong>{{ rowSummary(row) }}</strong>
                <span>{{ active === 'abonos' ? 'Importe y recaudo sujetos a validación' : 'Identidad y consentimiento sujetos a validación' }}</span>
              </div>
              <span class="imports-status" :class="'imports-status--' + rowStatus(row)">
                {{ row.errores?.length ? 'Con errores' : row.advertencias?.length ? 'Revisar' : 'Válida' }}
              </span>
            </div>
            <ul v-if="row.errores?.length" class="imports-row-details imports-row-errors">
              <li v-for="(error, idx) in row.errores" :key="idx">{{ error }}</li>
            </ul>
            <div v-if="row.advertencias?.length" class="imports-row-review">
              <ul class="imports-row-details"><li v-for="(warning, idx) in row.advertencias" :key="idx">{{ warning }}</li></ul>
              <label :for="'imports-reason-' + active + '-' + row.numero">
                Justificación de revisión <span class="imports-required">*</span>
                <textarea :id="'imports-reason-' + active + '-' + row.numero"
                  v-model.trim="reasons[active][row.numero]" rows="2" maxlength="500"
                  placeholder="Explica por qué se acepta esta coincidencia…" :disabled="busy || preview.estado === 'confirmado'"
                  :aria-invalid="(reasons[active][row.numero] || '').length > 0 && (reasons[active][row.numero] || '').length < 5"></textarea>
                <small>Mínimo 5 caracteres. La justificación quedará registrada con el lote.</small>
              </label>
            </div>
          </article>
        </div>

        <div class="imports-confirm-bar">
          <div>
            <strong>{{ preview.estado === 'confirmado' ? 'Importación completada' : hasErrors ? 'Corrige el archivo para continuar' : needsReview.length ? 'Revisa todas las advertencias' : 'Listo para confirmar' }}</strong>
            <p v-if="preview.estado === 'confirmado'">Se registraron {{ preview.resultado?.filas }} filas correctamente.</p>
            <p v-else-if="hasErrors">No se permite confirmar un archivo con errores. Descarga una plantilla nueva y corrige los datos.</p>
            <p v-else>Se insertará todo el archivo o no se insertará ninguna fila. El lote confirmado no puede revertirse.</p>
          </div>
          <button type="button" class="button button-primary imports-confirm"
            :disabled="busy || !ready || preview.estado === 'confirmado'"
            @click="confirmBatch">
            {{ busy && progress === 'confirming' ? 'Confirmando…' : preview.estado === 'confirmado' ? 'Lote confirmado' : 'Confirmar importación' }}
          </button>
        </div>
      </section>

      <div v-else class="imports-empty-state">
        <span aria-hidden="true">✓</span>
        <p>Al validar tu Excel verás aquí la vista previa, los errores y las advertencias por fila.</p>
      </div>

      <p v-if="active === 'abonos'" class="imports-rule-note">
        Los abonos exigen integrante y participación válidos. Las coincidencias se revisan antes de registrar;
        los cupos se asignan según el orden de las filas, sin desplazar inscripciones confirmadas.
      </p>
      <p v-else class="imports-rule-note">
        Los integrantes menores de edad y los registros sin consentimiento válido requieren su proceso específico.
        La importación no sustituye la autorización del representante legal.
      </p>
    </section>
  </div>
</template>
