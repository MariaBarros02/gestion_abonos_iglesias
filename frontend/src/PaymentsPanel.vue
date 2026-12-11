<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { formatMoney, parseMoney } from './money.js'

const props = defineProps({ pastoral: { type: Boolean, default: false } })
const emit = defineEmits(['session-ended'])
const catalog = ref({ recaudos: [], participantes: [], integrantes: [], medios: [], moneda: 'COP', zona: 'America/Bogota' })
const rows = ref([])
const sourceRows = ref([])
const search = ref('')
const page = ref(0)
const pageSize = 100
const total = ref(0)
const loadingMovements = ref(false)
let searchTimer
let searchRequest = 0
let movementsController = null
const totalPages = computed(() => Math.max(1, Math.ceil(total.value / pageSize)))
const firstResult = computed(() => total.value ? page.value * pageSize + 1 : 0)
const lastResult = computed(() => Math.min(total.value, (page.value + 1) * pageSize))
const registeredDate = value => value
  ? new Intl.DateTimeFormat('es-CO', {
      timeZone: catalog.value.zona, year: 'numeric', month: '2-digit', day: '2-digit',
      hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
    }).format(new Date(value)).replace(', ', ' ')
  : '—'
const pending = ref(false)
const error = ref('')
const notice = ref('')
const mode = ref('registrar')
const selected = ref(null)
const dialog = ref(null)
const modalTitle = ref(null)
const triggerButton = ref(null)
const modalOpen = ref(false)
const reset = () => ({
  recaudo_id: '', participante_id: '', tipo_pagador: 'integrante', pagador_id: '',
  pagador_externo: '', monto: '', nuevo_monto: '', medio_id: '',
  precision_recepcion: 'EXACT', recepcion_original: '', fecha_recepcion: '',
  referencia: '', notas: '', sin_cupo: false, motivo: '', destino_id: '',
})
const form = reactive(reset())
const accounts = computed(() => catalog.value.participantes.filter(p => String(p.recaudo_id) === String(form.recaudo_id)))
const sources = computed(() => {
  const options = sourceRows.value.filter(p => p.tipo === 'abono' || p.tipo === 'traslado_entrada')
  if (selected.value && !options.some(item => item.id === selected.value.id)) options.push(selected.value)
  return options
})
const destination = computed(() => catalog.value.participantes.filter(p => p.id !== selected.value?.participante_id))
const needsReason = computed(() => mode.value !== 'registrar' || form.sin_cupo)
// Nombres y colores basados en los tipos reales de iglesia.movimiento.
const movementBadges = {
  abono: { label: 'Abono', variant: 'income' },
  anulacion: { label: 'Anulación', variant: 'void' },
  devolucion: { label: 'Devolución', variant: 'refund' },
  traslado_salida: { label: 'Traslado · salida', variant: 'transfer' },
  traslado_entrada: { label: 'Traslado · entrada', variant: 'transfer' },
}
const movementBadge = item => item.tipo === 'abono' && item.reemplaza_id != null
  ? { label: 'Abono corregido', variant: 'adjustment' }
  : movementBadges[item.tipo] || { label: item.tipo.replaceAll('_', ' '), variant: 'neutral' }
const amount = value => formatMoney(value) || '0,00'
const canSubmit = computed(() => !pending.value)
function openManager(next = 'registrar', row = null) {
  triggerButton.value = document.activeElement
  setMode(next, row)
  dialog.value?.showModal()
  modalOpen.value = true
  nextTick(() => modalTitle.value?.focus())
}
function closeManager() {
  if (pending.value) return
  dialog.value?.close()
}
function onModalClose() {
  modalOpen.value = false
  triggerButton.value?.focus?.()
}
function onDialogBackdrop(event) {
  if (event.target === dialog.value) closeManager()
}
function setMode(next, row = null) {
  mode.value = next
  selected.value = row
  Object.assign(form, reset())
  if (row) {
    form.medio_id = catalog.value.medios[0]?.id || ''
  }
  error.value = ''
  notice.value = ''
}
async function api(path, options = {}) {
  const response = await fetch('/api/v1/admin/abonos/' + path, { ...options, headers: { 'X-Abonos-Request': '1', ...(options.headers || {}) } })
  if (response.status === 401) emit('session-ended')
  if (!response.ok) {
    let body = {}
    try { body = await response.json() } catch { /* sin cuerpo JSON */ }
    const messages = {
      denegado: 'No tienes permisos para esta operación.',
      monto_invalido: 'El monto debe ser positivo y tener como máximo dos decimales.',
      medio_invalido: 'Selecciona un medio de pago válido.',
      recaudo_no_disponible: 'Este recaudo no está activo o su vigencia terminó.',
      participante_invalido: 'El participante no pertenece al recaudo seleccionado.',
      participante_requerido: 'Selecciona un beneficiario inscrito en el recaudo.',
      inscripcion_requerida: 'Para abonar a este evento se requiere una inscripción activa.',
      destino_invalido: 'Selecciona un compromiso de destino válido.',
      inscripcion_destino_requerida: 'El destinatario debe estar inscrito en el evento correspondiente.',
      pagador_invalido: 'Selecciona un pagador válido o indica los datos del externo.',
      recepcion_invalida: 'Ingresa la fecha y hora reales o elige la opción de hora desconocida.',
      recepcion_futura: 'La fecha de recepción no puede ser futura.',
      excede_disponible: 'El importe supera el saldo disponible del movimiento original.',
      movimiento_ya_ajustado: 'Este movimiento ya fue ajustado y no puede anularse de nuevo.',
      sin_cupo_requiere_excepcion: 'No hay cupo disponible: activa la excepción y escribe la justificación.',
      justificacion_sin_cupo_requerida: 'La excepción sin cupo exige una justificación y una inscripción.',
      motivo_requerido: 'Escribe la justificación del ajuste.',
      origen_y_motivo_requeridos: 'Selecciona el movimiento original y explica el motivo.',
      destino_requerido: 'Selecciona un destino para el traslado.',
      sesion_requerida: 'Tu sesión terminó. Ingresa nuevamente.',
    }
    throw new Error(messages[body.detail] || (typeof body.detail === 'string' ? body.detail : 'No fue posible completar la solicitud.'))
  }
  return response.json()
}
async function loadMovements() {
  movementsController?.abort()
  const controller = new AbortController()
  movementsController = controller
  const request = ++searchRequest
  loadingMovements.value = true
  try {
    const query = new URLSearchParams({
      limite: String(pageSize), offset: String(page.value * pageSize), q: search.value.trim(),
    })
    const response = await api('movimientos?' + query, { signal: controller.signal })
    if (request !== searchRequest || controller.signal.aborted) return
    // Compatibilidad con respuestas simuladas por pruebas anteriores.
    rows.value = Array.isArray(response) ? response : response.items
    total.value = Array.isArray(response) ? response.length : Number(response.total)
    if (!Array.isArray(rows.value)) rows.value = []
    if (!search.value.trim() && page.value === 0) sourceRows.value = rows.value
    if (!Number.isFinite(total.value)) total.value = 0
    if (total.value && page.value >= totalPages.value) {
      page.value = totalPages.value - 1
      await loadMovements()
    }
  } catch (e) {
    if (controller.signal.aborted) return
    error.value = e.message
  } finally {
    if (request === searchRequest) loadingMovements.value = false
  }
}
async function load() {
  pending.value = true
  error.value = ''
  try {
    catalog.value = await api('catalogos')
    await loadMovements()
  } catch (e) { error.value = e.message }
  finally { pending.value = false }
}
function changePage(next) {
  if (next < 0 || next >= totalPages.value || loadingMovements.value) return
  page.value = next
  loadMovements()
}
function clearSearch() { search.value = '' }
watch(search, () => {
  page.value = 0
  clearTimeout(searchTimer)
  loadingMovements.value = true
  ++searchRequest
  movementsController?.abort()
  searchTimer = setTimeout(() => { loadMovements() }, 300)
})
function localIso(value) {
  // El backend interpreta el valor datetime-local en la zona horaria de la instancia.
  return value || null
}
async function save() {
  if (pending.value) return
  // Un movimiento existente siempre conserva su importe real; no se toma del formulario.
  if (mode.value !== 'registrar' && !selected.value) {
    error.value = 'Selecciona primero el movimiento que deseas gestionar.'
    return
  }
  const parsed = mode.value === 'registrar'
    ? parseMoney(form.monto)
    : parseMoney(String(selected.value.monto))
  if (!parsed) {
    error.value = mode.value === 'registrar'
      ? 'Ingresa un importe válido mayor que cero.'
      : 'El movimiento seleccionado no tiene un importe válido.'
    return
  }
  const extra = form.nuevo_monto ? parseMoney(form.nuevo_monto) : null
  if (form.nuevo_monto && !extra) { error.value = 'El nuevo monto no es válido.'; return }
  const payload = {
    accion: mode.value, monto: parsed, medio_id: Number(form.medio_id),
    referencia: form.referencia.trim() || null, notas: form.notas.trim() || null,
    motivo: form.motivo.trim() || null,
  }
  if (mode.value === 'registrar') {
    Object.assign(payload, {
      recaudo_id: Number(form.recaudo_id), participante_id: form.participante_id ? Number(form.participante_id) : null,
      tipo_pagador: form.tipo_pagador, pagador_id: form.tipo_pagador === 'integrante' ? Number(form.pagador_id) : null,
      pagador_externo: form.tipo_pagador === 'externo' ? form.pagador_externo.trim() : null,
      precision_recepcion: form.precision_recepcion,
      recepcion_original: form.precision_recepcion === 'EXACT' ? localIso(form.recepcion_original) : null,
      fecha_recepcion: form.precision_recepcion === 'DATE_ONLY' ? form.fecha_recepcion : null,
      sin_cupo: form.sin_cupo,
    })
  } else {
    payload.origen_id = selected.value?.id
    if (mode.value === 'corregir') payload.nuevo_monto = extra || selected.value?.monto
    if (mode.value === 'trasladar') payload.destino_id = Number(form.destino_id)
  }
  pending.value = true
  error.value = ''
  notice.value = ''
  try {
    const result = await api('operaciones', {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload),
    })
    notice.value = 'Operación registrada correctamente. Movimiento #' + result.id
    mode.value = 'registrar'
    selected.value = null
    Object.assign(form, reset())
    catalog.value = await api('catalogos')
    await loadMovements()
    if (search.value.trim() || page.value !== 0) {
      const response = await api('movimientos?limite=100&offset=0&q=')
      sourceRows.value = Array.isArray(response) ? response : response.items || []
    }
    dialog.value?.close()
  } catch (e) { error.value = e.message }
  finally { pending.value = false }
}
onMounted(load)
onBeforeUnmount(() => {
  clearTimeout(searchTimer)
  movementsController?.abort()
  if (dialog.value?.open) dialog.value.close()
})
</script>

<template>
  <div class="payments-panel">
    <header class="events-heading">
      <div><h2>Abonos y movimientos</h2>
        <p class="events-muted">Cada movimiento conserva su registro y trazabilidad. Los importes históricos sin hora quedan pendientes de aplicación.</p></div>
      <button type="button" class="button button-primary payments-manage-trigger" :disabled="pending" @click="openManager()">
        <span class="payments-manage-icon" aria-hidden="true">+</span><span>Gestionar abonos</span>
      </button>
    </header>
    <p v-if="error && !modalOpen" class="minor-modal-error" role="alert">{{ error }}</p>
    <p v-if="notice" class="payments-success" role="status">{{ notice }}</p>
    <section class="info-panel access-card payments-history">
      <div class="payments-history-header">
        <div><h3>Movimientos registrados</h3>
          <p class="events-muted">Consulta el historial por beneficiario, recaudo, importe, tipo o fecha.</p></div>
        <span class="payments-result-count" role="status" aria-live="polite">{{ total }} {{ total === 1 ? 'movimiento' : 'movimientos' }}</span>
      </div>
      <div class="payments-search-control">
        <svg class="payments-search-icon" aria-hidden="true" viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round">
          <circle cx="10.5" cy="10.5" r="6.5"></circle><path d="m16 16 5 5"></path>
        </svg>
        <input id="payments-search" v-model="search" type="search" autocomplete="off"
          aria-label="Buscar movimientos por beneficiario, recaudo, monto, tipo o fecha"
          placeholder="Buscar por beneficiario, recaudo, monto, tipo o fecha...">
        <button v-if="search" type="button" class="payments-search-clear" aria-label="Limpiar búsqueda" @click="clearSearch">×</button>
      </div>
      <p v-if="loadingMovements" class="payments-search-loading" role="status">Buscando movimientos…</p>
      <div class="payments-table-wrap" :aria-busy="loadingMovements">
        <table class="payments-table">
          <thead><tr><th>ID</th><th>Beneficiario</th><th>Recaudo</th><th>Monto</th><th>Tipo</th><th>Fecha</th><th>Acciones</th></tr></thead>
          <tbody>
            <tr v-for="item in rows" :key="item.id">
              <td data-label="ID">#{{ item.id }}</td><td data-label="Beneficiario">{{ item.beneficiario || 'Donación general' }}</td><td data-label="Recaudo">{{ item.recaudo }}</td>
              <td data-label="Monto">{{ amount(item.monto) }} {{ item.moneda }}</td><td data-label="Tipo"><span class="payments-type" :class="`payments-type--${movementBadge(item).variant}`">{{ movementBadge(item).label }}</span></td>
              <td data-label="Fecha">{{ item.fecha_recepcion || '—' }}
                <small v-if="item.precision_recepcion === 'DATE_ONLY'">Hora no conocida</small>
                <small v-if="item.registrado">Registrado: {{ registeredDate(item.registrado) }}</small></td>
              <td data-label="Acciones"><button v-if="item.tipo === 'abono' || item.tipo === 'traslado_entrada'" class="button button-primary payments-link" type="button" @click="openManager('devolver', item)">Gestionar</button></td>
            </tr>
            <tr v-if="!rows.length"><td colspan="7">{{ loadingMovements || pending ? 'Cargando movimientos…' : search.trim() ? 'No se encontraron movimientos que coincidan con la búsqueda' : 'No existen movimientos registrados.' }}</td></tr>
          </tbody>
        </table>
      </div>
      <div class="payments-mobile-cards" aria-label="Últimos movimientos">
        <article v-for="item in rows" :key="`mobile-${item.id}`" class="payments-mobile-card">
          <div class="payments-mobile-card-top">
            <span class="payments-mobile-id">Movimiento #{{ item.id }}</span>
            <span class="payments-type" :class="`payments-type--${movementBadge(item).variant}`">{{ movementBadge(item).label }}</span>
          </div>
          <h4>{{ item.beneficiario || 'Donación general' }}</h4>
          <p class="payments-mobile-fund">{{ item.recaudo }}</p>
          <div class="payments-mobile-card-bottom">
            <div><strong>{{ amount(item.monto) }} {{ item.moneda }}</strong>
              <small>{{ item.fecha_recepcion || '—' }}<template v-if="item.precision_recepcion === 'DATE_ONLY'"> · Hora no conocida</template></small>
              <small v-if="item.registrado">Registrado: {{ registeredDate(item.registrado) }}</small></div>
            <button v-if="item.tipo === 'abono' || item.tipo === 'traslado_entrada'" type="button" class="button button-primary payments-link" @click="openManager('devolver', item)">Gestionar</button>
          </div>
        </article>
        <p v-if="!rows.length" class="events-muted" role="status">{{ loadingMovements || pending ? 'Cargando movimientos…' : search.trim() ? 'No se encontraron movimientos que coincidan con la búsqueda' : 'No existen movimientos registrados.' }}</p>
      </div>
      <nav v-if="total > pageSize" class="payments-pagination" aria-label="Páginas de movimientos">
        <span>Mostrando {{ firstResult }}–{{ lastResult }} de {{ total }}</span>
        <div class="payments-pagination-actions">
          <button type="button" class="button" :disabled="page === 0 || loadingMovements" @click="changePage(page - 1)">Anterior</button>
          <span>Página {{ page + 1 }} de {{ totalPages }}</span>
          <button type="button" class="button" :disabled="page + 1 >= totalPages || loadingMovements" @click="changePage(page + 1)">Siguiente</button>
        </div>
      </nav>
    </section>
    <section v-if="pastoral" class="info-panel access-card payments-surplus">
      <div class="events-heading">
        <div><h3>Excedentes asociados</h3></div>
      </div>
      <div class="payments-table-wrap">
        <table class="payments-table">
          <thead><tr><th>Beneficiario</th><th>Recaudo</th><th>Excedente</th><th>Acción</th></tr></thead>
          <tbody>
            <tr v-for="p in catalog.participantes.filter(p => Number(p.excedente) > 0)" :key="p.id">
              <td>{{ p.nombre }}</td><td>{{ catalog.recaudos.find(r => r.id === p.recaudo_id)?.nombre || p.recaudo_id }}</td>
              <td>{{ amount(p.excedente) }} {{ catalog.moneda }}</td>
              <td><span class="events-muted">Seleccionar movimiento original para devolución o traslado</span></td>
            </tr>
            <tr v-if="!catalog.participantes.some(p => Number(p.excedente) > 0)">
              <td colspan="4">No hay excedentes asociados a compromisos activos.</td>
            </tr>
          </tbody>
        </table>
      </div>
    </section>
    <dialog ref="dialog" class="payments-dialog" aria-labelledby="payments-dialog-title" @close="onModalClose" @click="onDialogBackdrop" @cancel="pending && $event.preventDefault()">
      <div class="payments-dialog-shell">
        <header class="payments-dialog-header">
          <div class="payments-dialog-heading"><span class="payments-dialog-overline">MOVIMIENTOS FINANCIEROS</span>
            <h2 id="payments-dialog-title" ref="modalTitle" tabindex="-1">Gestionar abonos</h2>
            <p>Selecciona la operación y completa la información correspondiente.</p>
          </div>
          <button type="button" class="payments-close" aria-label="Cerrar gestión de abonos" :disabled="pending" @click="closeManager">×</button>
        </header>
        <div class="payments-dialog-body">
          <p v-if="error" class="minor-modal-error" role="alert">{{ error }}</p>
          <section class="payments-operation">
      <div class="payments-tabs" role="group" aria-label="Tipo de operación">
        <button v-for="item in [{ id:'registrar', label:'Registrar abono' }, { id:'corregir', label:'Corregir' },
          { id:'anular', label:'Anular' }, { id:'devolver', label:'Devolver' }, { id:'trasladar', label:'Trasladar' }]"
          :key="item.id" type="button" class="button" :class="{ 'button-primary': mode === item.id }" :aria-pressed="mode === item.id" @click="setMode(item.id)">{{ item.label }}</button>
      </div>
      <form class="payments-form" @submit.prevent="save">
        <template v-if="mode === 'registrar'">
          <label>Recaudo <select aria-label="Recaudo" v-model="form.recaudo_id" required @change="form.participante_id = ''">
            <option value="">Seleccionar recaudo</option>
            <option v-for="r in catalog.recaudos" :key="r.id" :value="r.id">{{ r.nombre }} ({{ r.modalidad }})</option>
          </select></label>
          <label>Beneficiario / compromiso <select v-model="form.participante_id" :required="catalog.recaudos.find(r => r.id == form.recaudo_id)?.modalidad !== 'voluntario'">
            <option value="">Sin beneficiario (solo donación voluntaria)</option>
            <option v-for="p in accounts" :key="p.id" :value="p.id">{{ p.nombre }} · {{ p.documento }} · Saldo {{ amount(p.pendiente) }}</option>
          </select></label>
          <label>Tipo de pagador <select v-model="form.tipo_pagador"><option value="integrante">Integrante</option>
            <option value="externo">Externo</option><option value="anonimo">Anónimo</option></select></label>
          <label v-if="form.tipo_pagador === 'integrante'">Pagador <select v-model="form.pagador_id" required>
            <option value="">Seleccionar integrante</option><option v-for="p in catalog.integrantes" :key="p.id" :value="p.id">{{ p.nombre }} · {{ p.documento }}</option>
          </select></label>
          <label v-else-if="form.tipo_pagador === 'externo'">Nombre del pagador externo<input v-model.trim="form.pagador_externo" required maxlength="200"></label>
          <div v-else class="payments-note">El movimiento quedará registrado con pagador anónimo.</div>
        </template>
        <template v-else>
          <label>Movimiento original <select :value="selected?.id || ''" required @change="selected = sources.find(s => s.id == $event.target.value) || null">
            <option value="">Seleccionar movimiento</option>
            <option v-for="s in sources" :key="s.id" :value="s.id">#{{ s.id }} · {{ s.recaudo }} · {{ amount(s.monto) }}</option>
          </select></label>
          <label v-if="mode === 'trasladar'">Compromiso destino <select v-model="form.destino_id" required>
            <option value="">Seleccionar destino</option><option v-for="p in destination" :key="p.id" :value="p.id">{{ p.nombre }} · {{ p.documento }}</option>
          </select></label>
        </template>
        <label v-if="mode === 'registrar'">Importe recibido ({{ catalog.moneda }}) <input v-model.trim="form.monto" inputmode="decimal" placeholder="80.000,00" required></label>
        <div v-else-if="selected" class="payments-selected-amount" aria-live="polite">
          <span>Importe del movimiento seleccionado</span>
          <strong>{{ amount(selected.monto) }} {{ selected.moneda || catalog.moneda }}</strong>
          <small>Se obtiene del registro original. No se puede modificar desde este formulario.</small>
        </div>
        <label v-if="mode === 'corregir'">Monto corregido <input v-model.trim="form.nuevo_monto" inputmode="decimal" placeholder="Nuevo monto"></label>
        <template v-if="mode === 'registrar'">
          <label>Precisión de recepción <select v-model="form.precision_recepcion"><option value="EXACT">Fecha y hora conocidas</option>
            <option value="DATE_ONLY">Solo fecha histórica (hora desconocida)</option></select></label>
          <label v-if="form.precision_recepcion === 'EXACT'">Fecha y hora real de recepción ({{ catalog.zona }}) <input v-model="form.recepcion_original" type="datetime-local" required></label>
          <label v-else>Fecha real de recepción <input v-model="form.fecha_recepcion" type="date" required></label>
          <label class="payments-checkbox"><input v-model="form.sin_cupo" type="checkbox"> Dinero recibido sin cupo disponible (excepción justificada)</label>
        </template>
        <label>Medio de pago <select v-model="form.medio_id" required><option value="">Seleccionar</option>
          <option v-for="m in catalog.medios" :key="m.id" :value="m.id">{{ m.nombre }}</option></select></label>
        <label>Referencia (opcional)<input v-model="form.referencia" maxlength="200"></label>
        <label>Notas (opcional)<textarea v-model="form.notas" rows="2" maxlength="2000"></textarea></label>
        <label v-if="needsReason">Justificación <textarea v-model="form.motivo" rows="2" maxlength="1000" required></textarea></label>
        <div class="payments-actions"><button class="button button-primary" type="submit" :disabled="!canSubmit">{{ pending ? 'Procesando…' : 'Validar y confirmar' }}</button>
          <button type="button" class="button" :disabled="pending" @click="setMode('registrar')">Limpiar</button>
          <button type="button" class="button payments-cancel" :disabled="pending" @click="closeManager">Cerrar</button></div>
      </form>
      <p class="payments-dialog-footnote">Devoluciones y traslados requieren motivo. La gestión administrativa de excedentes permanece reservada a Pastoral.</p>
          </section>
        </div>
      </div>
    </dialog>
  </div>
</template>
