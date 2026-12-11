<script setup>
import { computed, nextTick, onMounted, onUnmounted, ref } from 'vue'
import ActionNotice from './ActionNotice.vue'
import DataTable from './DataTable.vue'
import FormField from './FormField.vue'
import ImageUpload from './ImageUpload.vue'
import MoneyInput from './MoneyInput.vue'
import MultiChoice from './MultiChoice.vue'
import { formatMoney } from './money.js'

const emit = defineEmits(['session-ended'])
const events = ref([])
const categories = ref([])
const members = ref([])
const memberSearch = ref('')
let searchTimer
const enrollmentSearch = ref('')
const enrollmentMatches = ref([])
const enrollmentSearching = ref(false)
const enrollmentResultsOpen = ref(false)
let enrollmentTimer
const offset = ref(0)
const next = ref(null)
const selected = ref(null)
const detail = ref(null)
const selectedFundMode = ref(null)
const enrollmentPage = ref(0)
const form = ref(null)
const policy = ref(null)
const enrollment = ref({ integrante_id: '', motivo: '', precio: '' })
const transition = ref({ estado: '', motivo: '' })
const enrollmentChange = ref({ id: null, accion: '', motivo: '', horas: null })
const notice = ref('')
const error = ref('')
const busy = ref(false)
const eventDialog = ref(null)
const detailDialog = ref(null)
const policyDialog = ref(null)
const actionDialog = ref(null)
const enrollmentDialog = ref(null)
const columns = [
  { key: 'nombre', label: 'Actividad' }, { key: 'tipo', label: 'Tipo' }, { key: 'fecha', label: 'Inicio' },
  { key: 'estado', label: 'Estado' }, { key: 'cupo', label: 'Participación' },
  { key: 'actions', label: 'Acciones' },
]
const statuses = { borrador: 'Borrador', activo: 'Activo', finalizado: 'Finalizado', cancelado: 'Cancelado', archivado: 'Archivado' }
const reservationLabels = { inmediata: 'Inmediata', minimo: 'Por abono mínimo', temporal: 'Temporal' }
const genderOptions = [{ value: 'F', label: 'Femenino' }, { value: 'M', label: 'Masculino' }, { value: 'NR', label: 'Prefiere no responder' }]
const eligibleOptions = computed(() => {
  const choices = members.value.map(member => ({ value: member.id, label: `${member.nombres} ${member.apellidos} · ${member.documento}` }))
  for (const id of [...(form.value?.elegibles || []), ...(form.value?.inscritos_iniciales || [])]) if (!choices.some(choice => choice.value === id)) choices.unshift({ value: id, label: `Integrante #${id} · seleccionado` })
  return choices
})
const currency = value => value == null ? '—' : `$ ${formatMoney(value)} COP`
const visibleEnrollments = computed(() => detail.value?.inscripciones?.slice(enrollmentPage.value * 10, enrollmentPage.value * 10 + 10) || [])
const dateLabel = value => value ? new Intl.DateTimeFormat('es-CO', { dateStyle: 'medium', timeStyle: 'short' }).format(new Date(value)) : '—'
const localDate = value => value ? new Date(new Date(value).getTime() - new Date(value).getTimezoneOffset() * 60000).toISOString().slice(0, 16) : ''
const toUtc = value => value ? new Date(value).toISOString() : null

async function api(path, method = 'GET', data) {
  const response = await fetch(`/api/v1/admin/${path}`, method === 'GET' ? undefined : {
    method, headers: { 'X-Abonos-Request': '1', 'Content-Type': 'application/json' }, body: JSON.stringify(data),
  })
  if (response.status === 401 || response.status === 403) emit('session-ended')
  if (!response.ok) {
    let detail = 'No se pudo completar la acción.'
    try { detail = (await response.json()).detail || detail } catch { /* empty response */ }
    const messages = {
      '-1': 'El registro no existe.', '-2': 'El evento ya no se puede editar.',
      '-3': 'El recaudo no está disponible.', '-4': 'No se puede cambiar el recaudo con inscripciones.',
      '-5': 'La capacidad no puede ser menor a los cupos ocupados.',
      '-6': 'La lista de integrantes elegibles contiene un registro inactivo o restringido.',
      sin_cupos: 'No hay cupos disponibles.', ya_inscrito: 'El integrante ya está inscrito.',
      integrante_no_elegible: 'El integrante no cumple las condiciones del evento.',
      motivo_requerido: 'Ingresa un motivo.', transicion_invalida: 'Este cambio de estado no está permitido.',
      recaudo_o_fecha_invalida: 'El recaudo debe estar activo y la fecha del evento vigente.',
      politica_invalida: 'Revisa los valores de la política de reserva.', evento_no_disponible: 'El evento no está activo.',
      recaudo_invalido: 'Revisa la categoría y el responsable del recaudo.',
      catalogo_invalido: 'La categoría o el responsable no están disponibles.',
      estado_invalido: 'Este cambio de estado no está permitido.',
      precio_con_participantes: 'No se puede cambiar la modalidad o el precio cuando ya hay participantes.',
      precio_individual_requerido: 'Asigna un precio a cada integrante seleccionado.',
      precio_individual_requiere_inscripcion_manual: 'La modalidad individual requiere inscripción manual para asignar el precio de cada persona.',
      etapas_requeridas: 'Agrega al menos una etapa de precio con fechas y valor.',
      precio_bloqueado: 'Este precio ya fue adquirido y no se puede modificar.',
      crear_recaudo_nuevo_para_evento: 'Los eventos de pago requieren un recaudo nuevo.',
      objetivo_invalido: 'Revisa las condiciones del público objetivo.',
      'etapa:-3': 'Revisa el nombre, fechas y precio de la etapa.',
      'etapa:-4': 'No se puede cambiar el nombre ni las fechas de una etapa iniciada.',
      'etapa:-5': 'Escribe el motivo del cambio de etapa.',
      'etapa:-6': 'Las fechas de las etapas no pueden solaparse.',
    }
    throw new Error(messages[String(detail)] || messages[String(detail).split(':')[0]] || (Array.isArray(detail) ? 'Revisa los datos del formulario.' : String(detail)))
  }
  return response.json()
}

async function run(task) {
  busy.value = true
  notice.value = ''
  error.value = ''
  try { await task(); notice.value = 'Cambios guardados.' }
  catch (e) { error.value = e.message }
  finally { busy.value = false }
}

async function load(page = 0) {
  const result = await api(`eventos/gestion?limite=10&offset=${page}`)
  events.value = result.items.map(item => ({ ...item, clave: `${item.tipo}:${item.id}` }))
  offset.value = page
  next.value = result.siguiente_offset
  if (selected.value?.tipo === 'evento') {
    selected.value = events.value.find(e => e.tipo === 'evento' && e.id === selected.value.id) || selected.value
    detail.value = await api(`eventos/${selected.value.id}`)
  }
}
async function catalogs() {
  const [memberPage, categoryList] = await Promise.all([
    api('integrantes?limite=50&offset=0'), api('catalogos/categorias'),
  ])
  categories.value = categoryList.filter(item => item.activo)
  members.value = memberPage.items.filter(x => x.estado === 'activo')
}
function findMembers() {
  clearTimeout(searchTimer)
  searchTimer = setTimeout(async () => {
    const term = memberSearch.value
    try {
      const page = await api(`integrantes?limite=50&offset=0&q=${encodeURIComponent(term)}`)
      if (memberSearch.value === term) members.value = page.items.filter(x => x.estado === 'activo')
    } catch (e) { error.value = e.message }
  }, 220)
}
function findEnrollmentMembers() {
  enrollment.value.integrante_id = ''
  enrollmentMatches.value = []
  enrollmentResultsOpen.value = !!enrollmentSearch.value.trim()
  clearTimeout(enrollmentTimer)
  if (!enrollmentResultsOpen.value) { enrollmentSearching.value = false; return }
  enrollmentSearching.value = true
  enrollmentTimer = setTimeout(async () => {
    const term = enrollmentSearch.value.trim()
    try {
      const page = await api(`integrantes?limite=50&offset=0&q=${encodeURIComponent(term)}`)
      if (enrollmentSearch.value.trim() === term && !enrollment.value.integrante_id)
        enrollmentMatches.value = page.items.filter(x => x.estado === 'activo')
    } catch (e) { error.value = e.message }
    finally { enrollmentSearching.value = false }
  }, 200)
}
function chooseEnrollmentMember(member) {
  enrollment.value.integrante_id = member.id
  enrollmentSearch.value = `${member.nombres} ${member.apellidos} · ${member.documento}`
  enrollmentMatches.value = []
  enrollmentResultsOpen.value = false
}
function keepEventSectionOpen(event) {
  if (!event.target.open) return
  eventDialog.value?.querySelectorAll('.events-form-details').forEach(section => {
    if (section !== event.target) section.open = false
  })
}

function fundFields(source = {}) {
  return { categoria_id: source.categoria_id || '', modalidad: source.modalidad || 'fijo',
    precio: source.precio ?? '', meta: source.meta ?? '', responsable_id: source.responsable_id || '',
    permanente: Boolean(source.permanente),
    etapas: (source.etapas || []).map(stage => ({ ...stage, inicio: localDate(stage.inicio), fin: localDate(stage.fin), motivo: '', dirty: false })),
    participantes: (source.participantes || []).map(participant => ({ ...participant, precio: participant.compromiso ?? '', motivo: '', dirty: false })) }
}
function addStage() {
  form.value.fondo.etapas.push({ id: null, nombre: '', inicio: '', fin: '', precio: '', motivo: '', dirty: true })
}
async function openEvent(item = null) {
  error.value = ''
  let fund = null
  if (item?.tipo === 'recaudo') {
    try { fund = await api(`recaudos/${item.id}`) }
    catch (e) { error.value = e.message; return }
  }
  if (item?.tipo === 'evento' && item.recaudo_id) {
    try { fund = await api(`recaudos/${item.recaudo_id}`) }
    catch (e) { error.value = e.message; return }
  }
  form.value = item ? {
    ...item, tipo: item.tipo || 'evento', inicio: localDate(item.inicio), fin: localDate(item.fin),
    inscripcion_inicio: localDate(item.inscripcion_inicio), inscripcion_fin: localDate(item.inscripcion_fin),
    elegibles: [...(item.tipo === 'recaudo' ? (fund?.objetivo?.elegibles || []) : (detail.value?.elegibles || []))],
    inscritos_iniciales: [], precios: {}, generos: [...(item.tipo === 'recaudo' ? (fund?.objetivo?.generos || []) : (item.generos || []))],
    edad_min: item.tipo === 'recaudo' ? (fund?.objetivo?.edad_min ?? '') : (item.edad_min ?? ''),
    edad_max: item.tipo === 'recaudo' ? (fund?.objetivo?.edad_max ?? '') : (item.edad_max ?? ''),
    seleccion_individual: item.tipo === 'recaudo' ? Boolean(fund?.objetivo?.seleccion_individual) : Boolean(item.seleccion_individual),
    financiacion: item.tipo === 'evento' && item.recaudo_id ? 'vinculado' : 'gratis',
    fondo: fundFields(fund),
  } : {
    id: null, tipo: 'evento', nombre: '', descripcion: '', imagen: null, inicio: '', fin: '',
    inscripcion_inicio: localDate(new Date()), inscripcion_fin: '', recaudo_id: null, capacidad: '',
    edad_min: '', edad_max: '', generos: [], elegibles: [], inscritos_iniciales: [], precios: {},
    publicado: false, autoinscripcion: false, seleccion_individual: false, financiacion: 'gratis',
    fondo: fundFields(),
  }
  eventDialog.value?.showModal()
}
function fundPayload() {
  const source = form.value
  const isEvent = source.tipo === 'evento'
  return { nombre: source.nombre, descripcion: source.descripcion, imagen: source.imagen,
    categoria_id: Number(source.fondo.categoria_id), responsable_id: source.fondo.responsable_id || null,
    modalidad: source.fondo.modalidad, precio: source.fondo.modalidad === 'fijo' ? source.fondo.precio : null,
    meta: source.fondo.meta || null,
    inicio: toUtc(isEvent ? source.inscripcion_inicio : source.inicio),
    fin: toUtc(isEvent ? source.fin : source.fin),
    estado: 'activo', publico: Boolean(source.publicado), publicado: Boolean(source.publicado),
    permanente: !isEvent && source.fondo.permanente,
    objetivo: isEvent ? undefined : {
      edad_min: source.edad_min === '' ? null : source.edad_min,
      edad_max: source.edad_max === '' ? null : source.edad_max,
      generos: source.generos, seleccion_individual: source.seleccion_individual, elegibles: source.elegibles },
    participantes: !isEvent ? source.inscritos_iniciales.map(id => ({ integrante_id: id,
      precio: source.fondo.modalidad === 'variable' ? source.precios[id] : null })) : [],
    precios_actualizados: source.fondo.participantes.filter(item => item.dirty)
      .map(item => ({ id: item.id, precio: item.precio, motivo: item.motivo })),
    etapas: source.fondo.modalidad === 'escalonado' ? source.fondo.etapas.filter(item => item.dirty)
      .map(item => ({ id: item.id, nombre: item.nombre, inicio: toUtc(item.inicio), fin: toUtc(item.fin),
        precio: item.precio, motivo: item.motivo || null })) : [] }
}
async function saveEvent() {
  const invalid = [...eventDialog.value.querySelectorAll('input, select, textarea')]
    .find(field => field.willValidate && !field.checkValidity())
  if (invalid) {
    invalid.closest('.events-form-details')?.setAttribute('open', '')
    await nextTick()
    invalid.focus()
    invalid.reportValidity()
    return
  }
  await run(async () => {
    if (new Date(form.value.fin) <= new Date(form.value.inicio)) throw new Error('La fecha final debe ser posterior al inicio.')
    if (form.value.seleccion_individual && !form.value.elegibles.length) throw new Error('Selecciona al menos un integrante elegible.')
    if (form.value.seleccion_individual && form.value.inscritos_iniciales.some(id => !form.value.elegibles.includes(id)))
      throw new Error('Los inscritos iniciales deben pertenecer al público objetivo seleccionado.')
    if (form.value.fondo.modalidad === 'variable' && (form.value.tipo === 'recaudo' || form.value.financiacion !== 'gratis') &&
      form.value.inscritos_iniciales.some(id => !form.value.precios[id]))
      throw new Error('Asigna un precio a cada integrante seleccionado.')
    if (form.value.tipo === 'evento' && form.value.financiacion !== 'gratis' &&
      form.value.fondo.modalidad === 'variable' && form.value.autoinscripcion)
      throw new Error('La modalidad individual requiere inscripción manual para asignar el precio de cada persona.')
    if (form.value.tipo === 'recaudo') {
      await api(form.value.id ? `recaudos/${form.value.id}` : 'recaudos', form.value.id ? 'PUT' : 'POST', fundPayload())
      eventDialog.value.close()
      await load(0)
      await catalogs()
      return
    }
    if (new Date(form.value.inscripcion_fin || form.value.inicio) <= new Date(form.value.inscripcion_inicio))
      throw new Error('El fin de las inscripciones debe ser posterior a su inicio.')
    const data = { ...form.value, inicio: toUtc(form.value.inicio), fin: toUtc(form.value.fin),
      inscripcion_inicio: toUtc(form.value.inscripcion_inicio), inscripcion_fin: toUtc(form.value.inscripcion_fin || form.value.inicio),
      recaudo_id: form.value.financiacion === 'vinculado' ? form.value.recaudo_id : null,
      recaudo_datos: ['vinculado', 'nuevo'].includes(form.value.financiacion) ? fundPayload() : null,
      precios_individuales: form.value.financiacion !== 'gratis' && form.value.fondo.modalidad === 'variable'
        ? form.value.inscritos_iniciales.map(id => ({ integrante_id: id, precio: form.value.precios[id] })) : [],
      capacidad: form.value.capacidad || null,
      edad_min: form.value.edad_min === '' ? null : form.value.edad_min,
      edad_max: form.value.edad_max === '' ? null : form.value.edad_max,
      publico: Boolean(form.value.publicado), publicado: Boolean(form.value.publicado),
    }
    const id = form.value.id
    await api(id ? `eventos/${id}` : 'eventos', id ? 'PUT' : 'POST', data)
    eventDialog.value.close()
    await load(0)
    await catalogs()
  })
}
async function choose(event) {
  busy.value = true
  error.value = ''
  try {
    selected.value = event
    detail.value = await api(`eventos/${event.id}`)
    selectedFundMode.value = event.recaudo_id ? (await api(`recaudos/${event.recaudo_id}`)).modalidad : null
    enrollmentPage.value = 0
    policy.value = { modalidad: detail.value.politica?.modalidad || 'inmediata',
      minimo: detail.value.politica?.minimo || '', horas: detail.value.politica?.horas || '', motivo: '' }
    notice.value = ''
    await nextTick()
    detailDialog.value?.showModal()
  } catch (e) { error.value = e.message }
  finally { busy.value = false }
}
async function changePage(page) {
  busy.value = true
  error.value = ''
  try { await load(page) } catch (e) { error.value = e.message }
  finally { busy.value = false }
}
async function savePolicy() {
  await run(async () => {
    await api(`eventos/${selected.value.id}/politica`, 'POST', {
      modalidad: policy.value.modalidad, minimo: policy.value.modalidad === 'inmediata' ? null : policy.value.minimo,
      horas: policy.value.modalidad === 'temporal' ? Number(policy.value.horas) : null, motivo: policy.value.motivo,
    })
    policyDialog.value.close()
    detail.value = await api(`eventos/${selected.value.id}`)
  })
}
async function enroll() {
  await run(async () => {
    if (!enrollment.value.integrante_id) throw new Error('Selecciona un integrante de las coincidencias.')
    if (selectedFundMode.value === 'variable' && !enrollment.value.precio) throw new Error('Asigna un precio individual.')
    await api(`eventos/${selected.value.id}/inscripciones`, 'POST', {
      ...enrollment.value, precio: selectedFundMode.value === 'variable' ? enrollment.value.precio : null,
    })
    enrollmentDialog.value.close()
    enrollment.value = { integrante_id: '', motivo: '', precio: '' }
    enrollmentSearch.value = ''
    enrollmentMatches.value = []
    await load(offset.value)
  })
}
function openAction(status) {
  transition.value = { estado: status, motivo: '' }
  actionDialog.value?.showModal()
}
async function changeState() {
  await run(async () => {
    await api(`eventos/${selected.value.id}/estado`, 'POST', transition.value)
    actionDialog.value.close()
    await load(offset.value)
  })
}
async function changeEnrollment() {
  await run(async () => {
    await api(`eventos/inscripciones/${enrollmentChange.value.id}/accion`, 'POST', enrollmentChange.value)
    enrollmentChange.value = { id: null, accion: '', motivo: '', horas: null }
    await load(offset.value)
  })
}
onMounted(async () => {
  busy.value = true
  try { await Promise.all([load(), catalogs()]) }
  catch (e) { error.value = e.message }
  finally { busy.value = false }
})
onUnmounted(() => { clearTimeout(searchTimer); clearTimeout(enrollmentTimer) })
</script>

<template>
  <section class="events-panel space-y-4" :aria-busy="busy">
    <header class="events-heading"><div><h2>Eventos y recaudos</h2><p>Gestiona actividades, inscripciones y pagos desde un solo lugar.</p></div>
      <div class="events-actions"><button class="button button-primary" type="button" @click="openEvent()">Crear actividad</button></div></header>
    <ActionNotice v-if="notice" code="saved">{{ notice }}</ActionNotice>
    <ActionNotice v-if="error" code="sessionFailed">{{ error }}</ActionNotice>
    <div class="info-panel access-card"><DataTable :columns="columns" :rows="events" row-key="clave" :offset="offset" :next="next" :busy="busy"
      :page-size="10" empty-label="Todavía no hay eventos ni recaudos. Crea la primera actividad." @page="changePage">
      <template #nombre="{ row }"><strong>{{ row.nombre }}</strong><small v-if="row.recaudo" class="events-muted">Recaudo: {{ row.recaudo }}</small></template>
      <template #tipo="{ row }">{{ row.tipo === 'recaudo' ? 'Recaudo' : 'Evento' }}</template>
      <template #fecha="{ row }">{{ dateLabel(row.inicio) }}</template>
      <template #estado="{ row }"><span class="events-badge">{{ statuses[row.estado] }}</span><small v-if="row.publicado" class="events-muted">Publicado</small></template>
      <template #cupo="{ row }">{{ row.tipo === 'recaudo' ? `${row.inscritos} participantes` : row.capacidad == null ? `${row.inscritos} inscritos` : `${Number(row.asegurados) + Number(row.temporales)} / ${row.capacidad} cupos` }}</template>
      <template #actions="{ row }"><button type="button" class="button button-secondary" @click="row.tipo === 'recaudo' ? openEvent(row) : choose(row)">{{ row.tipo === 'recaudo' ? 'Editar' : 'Ver detalles' }}</button></template>
    </DataTable></div>

    <dialog ref="detailDialog" class="member-dialog events-detail-dialog" @close="selected = null; detail = null; enrollmentChange.id = null">
      <section v-if="selected && detail" class="info-panel access-card space-y-4">
        <button class="button button-secondary" type="button" @click="detailDialog.close()">← Volver a eventos</button>
        <div class="events-heading"><div><h3>{{ selected.nombre }} · {{ selected.capacidad == null ? 'Sin límite' : `${selected.capacidad} cupos` }}</h3>
          <p>{{ dateLabel(selected.inicio) }} – {{ dateLabel(selected.fin) }} · {{ statuses[selected.estado] }}</p></div>
          <div class="events-actions"><button class="button button-secondary" type="button" @click="openEvent(selected)">Editar</button>
            <button v-if="selected.estado === 'borrador'" class="button button-primary" type="button" @click="openAction('activo')">Activar</button>
            <button v-if="selected.estado === 'activo'" class="button button-secondary" type="button" @click="openAction('finalizado')">Finalizar</button>
            <button v-if="['borrador', 'activo'].includes(selected.estado)" class="button button-danger" type="button" @click="openAction('cancelado')">Cancelar</button>
            <button v-if="['finalizado', 'cancelado'].includes(selected.estado)" class="button button-secondary" type="button" @click="openAction('archivado')">Archivar</button></div></div>
        <div class="events-stats"><div><small>Inscritos</small><strong>{{ selected.inscritos }}</strong></div>
          <div><small>Asegurados</small><strong>{{ selected.asegurados }}</strong></div>
          <div><small>Temporales</small><strong>{{ selected.temporales }}</strong></div>
          <div><small>Disponibles</small><strong>{{ selected.disponibles ?? '∞' }}</strong></div></div>
        <div class="events-progress" v-if="selected.capacidad"><span :style="{ width: `${Math.min(100, 100 * (Number(selected.asegurados) + Number(selected.temporales)) / selected.capacidad)}%` }"></span></div>
        <div class="events-actions"><button class="button button-secondary" type="button" :disabled="selected.estado !== 'activo'" @click="enrollmentDialog.showModal()">Inscripción manual</button>
          <button class="button button-secondary" type="button" :disabled="!['activo', 'borrador'].includes(selected.estado)" @click="policyDialog.showModal()">Política de reserva</button>
          <span class="events-muted">{{ reservationLabels[detail.politica?.modalidad] || 'Inmediata' }}</span></div>
        <div class="data-table-scroll"><table class="data-table"><thead><tr><th>Integrante</th><th>Inscripción</th><th>Cupo</th><th>Pago</th><th>Acciones</th></tr></thead>
          <tbody><tr v-for="item in visibleEnrollments" :key="item.id"><td>{{ item.nombre }}<small class="events-muted">{{ item.documento }}</small></td>
            <td>{{ item.estado }}</td><td><span class="events-badge">{{ item.cupo }}</span></td>
            <td>{{ currency(item.abonado) }} / {{ currency(item.compromiso) }}</td>
            <td><div v-if="item.estado === 'activa'" class="events-actions">
              <button class="button button-danger" type="button" @click="enrollmentChange = { id: item.id, accion: 'cancelar', motivo: '', horas: null }">Cancelar</button>
              <button v-if="item.cupo === 'temporal'" class="button button-secondary" type="button" @click="enrollmentChange = { id: item.id, accion: 'ampliar', motivo: '', horas: 24 }">Ampliar plazo</button>
            </div></td></tr><tr v-if="!detail.inscripciones?.length"><td colspan="5" class="data-table-empty">Todavía no hay inscripciones.</td></tr></tbody></table></div>
        <nav v-if="detail.inscripciones?.length > 10" class="data-table-pagination" aria-label="Paginación de inscripciones">
          <button class="button" type="button" :disabled="enrollmentPage === 0" @click="enrollmentPage--">Anterior</button>
          <span>Página {{ enrollmentPage + 1 }}</span>
          <button class="button" type="button" :disabled="(enrollmentPage + 1) * 10 >= detail.inscripciones.length" @click="enrollmentPage++">Siguiente</button>
        </nav>
        <form v-if="enrollmentChange.id" class="events-inline-action" @submit.prevent="changeEnrollment">
          <FormField label="Motivo" required><input v-model="enrollmentChange.motivo" required maxlength="1000"></FormField>
          <FormField v-if="enrollmentChange.accion === 'ampliar'" label="Horas adicionales" required><input v-model.number="enrollmentChange.horas" type="number" min="1" max="8760" required></FormField>
          <button class="button button-primary" type="submit">Confirmar {{ enrollmentChange.accion }}</button>
          <button class="button" type="button" @click="enrollmentChange.id = null">Cerrar</button></form>
      </section>
    </dialog>

    <dialog ref="eventDialog" class="member-dialog" @close="form = null"><form v-if="form" class="access-card space-y-4" novalidate @submit.prevent="saveEvent">
      <div class="member-dialog-heading"><h3>{{ form.id ? `Editar ${form.tipo}` : 'Crear actividad' }}</h3><button class="button" type="button" @click="eventDialog.close()">Cerrar</button></div>
      <p class="events-form-intro">Completa los datos principales. Abre las opciones adicionales solo si las necesitas.</p>
      <p v-if="error" class="minor-modal-error" role="alert">{{ error }}</p>
      <FormField label="Tipo" required hint="El tipo no se puede cambiar después de crear la actividad."><select v-model="form.tipo" required :disabled="!!form.id">
        <option value="evento">Evento · inscripción y ejecución</option><option value="recaudo">Recaudo · una ventana de inicio y fin</option></select></FormField>
      <fieldset class="events-form-section"><legend>Datos principales</legend><div class="events-grid">
        <FormField label="Nombre" required><input v-model="form.nombre" required maxlength="160"></FormField>
        <FormField label="Descripción"><textarea v-model="form.descripcion" rows="2" maxlength="10000"></textarea></FormField>
        <FormField label="Imagen"><ImageUpload v-model="form.imagen" /></FormField>
        <FormField :label="form.tipo === 'evento' ? 'Inicio del evento' : 'Inicio del recaudo'" required><input v-model="form.inicio" type="datetime-local" required></FormField>
        <FormField :label="form.tipo === 'evento' ? 'Fin del evento' : 'Fin del recaudo'" required><input v-model="form.fin" type="datetime-local" required></FormField>
      </div></fieldset>
      <details v-if="form.tipo === 'evento'" class="events-form-details" @toggle="keepEventSectionOpen"><summary>Inscripciones <small>Plazos, cupos y registro autónomo</small></summary><div class="events-grid">
        <FormField label="Inicio de inscripciones" required><input v-model="form.inscripcion_inicio" type="datetime-local" required></FormField>
        <FormField label="Fin de inscripciones" hint="Por defecto, al iniciar el evento."><input v-model="form.inscripcion_fin" type="datetime-local"></FormField>
        <FormField label="Capacidad" hint="Sin límite si se deja vacío."><input v-model.number="form.capacidad" type="number" min="1"></FormField>
        <label class="events-toggle"><input v-model="form.autoinscripcion" type="checkbox"
          :disabled="form.financiacion !== 'gratis' && form.fondo.modalidad === 'variable'"><span class="events-toggle-copy"><strong>Permitir autoinscripción</strong>
          <small>{{ form.financiacion !== 'gratis' && form.fondo.modalidad === 'variable' ? 'El precio individual requiere inscripción manual.' : 'Los integrantes podrán registrarse con un código vigente.' }}</small></span></label>
      </div></details>
      <details class="events-form-details" @toggle="keepEventSectionOpen"><summary>Recaudo y publicación <small>Categoría, modalidad, precio y visibilidad</small></summary>
        <div v-if="form.tipo === 'evento'" class="events-grid"><FormField label="Financiación" required><select v-model="form.financiacion" required>
          <option value="gratis">Gratuito, sin recaudo</option><option value="nuevo">Evento de pago · crear recaudo nuevo</option>
          <option v-if="form.id && form.recaudo_id" value="vinculado">Editar el recaudo asociado</option>
        </select></FormField></div>
        <div v-if="form.tipo === 'recaudo' || ['nuevo', 'vinculado'].includes(form.financiacion)" class="events-grid">
          <FormField label="Categoría" required><select v-model="form.fondo.categoria_id" required><option value="" disabled>Seleccionar categoría</option>
            <option v-for="item in categories" :key="item.id" :value="item.id">{{ item.nombre }}</option></select></FormField>
          <FormField label="Modalidad" required><select v-model="form.fondo.modalidad" required><option value="fijo">Fijo único</option>
            <option value="escalonado">Fijo escalonado</option><option value="variable">Variable individual</option><option value="voluntario">Voluntario</option></select></FormField>
          <FormField v-if="form.fondo.modalidad === 'fijo'" label="Precio" required><MoneyInput v-model="form.fondo.precio" required /></FormField>
          <div v-if="form.fondo.modalidad === 'escalonado'" class="events-span space-y-3">
            <div class="events-heading"><div><h4>Etapas de precio</h4><p>Los periodos no pueden solaparse. Los cambios conservan versiones anteriores.</p></div>
              <button class="button button-secondary" type="button" @click="addStage">Agregar etapa</button></div>
            <div v-for="(stage, index) in form.fondo.etapas" :key="stage.id || `nueva-${index}`" class="events-stage-card">
              <div class="events-grid">
                <FormField label="Nombre de etapa" required><input v-model.trim="stage.nombre" required maxlength="160" @input="stage.dirty = true"></FormField>
                <FormField label="Precio de etapa" required><MoneyInput v-model="stage.precio" required @update:model-value="stage.dirty = true" /></FormField>
                <FormField label="Inicio" required><input v-model="stage.inicio" type="datetime-local" required @input="stage.dirty = true"></FormField>
                <FormField label="Fin" required><input v-model="stage.fin" type="datetime-local" required @input="stage.dirty = true"></FormField>
                <FormField v-if="stage.id && stage.dirty" label="Justificación del cambio" required><textarea v-model.trim="stage.motivo" required maxlength="1000"></textarea></FormField>
              </div>
              <button v-if="!stage.id" class="button button-secondary" type="button" @click="form.fondo.etapas.splice(index, 1)">Quitar etapa nueva</button>
            </div>
            <p v-if="!form.fondo.etapas.length" class="events-muted">Agrega al menos una etapa con sus fechas y precio.</p>
          </div>
          <FormField label="Meta"><MoneyInput v-model="form.fondo.meta" /></FormField>
          <FormField label="Responsable"><select v-model="form.fondo.responsable_id"><option value="">Sin asignar</option>
            <option v-if="form.fondo.responsable_id && !members.some(member => member.id === form.fondo.responsable_id)" :value="form.fondo.responsable_id">Integrante #{{ form.fondo.responsable_id }}</option>
            <option v-for="member in members" :key="member.id" :value="member.id">{{ member.nombres }} {{ member.apellidos }}</option></select></FormField>
          <label v-if="form.tipo === 'recaudo'" class="events-toggle"><input v-model="form.fondo.permanente" type="checkbox"><span class="events-toggle-copy"><strong>Recaudo permanente</strong><small>Permanece en el historial después del cierre.</small></span></label>
          <div v-if="form.fondo.modalidad === 'variable' && form.fondo.participantes.length" class="events-span space-y-3">
            <h4>Precio por integrante</h4>
            <div v-for="participant in form.fondo.participantes" :key="participant.id" class="events-stage-card events-grid">
              <FormField :label="participant.nombre" required><MoneyInput v-model="participant.precio" required
                :disabled="!!participant.precio_adquirido" @update:model-value="participant.dirty = true" /></FormField>
              <FormField v-if="participant.dirty" label="Motivo del cambio" required><input v-model.trim="participant.motivo" required maxlength="1000"></FormField>
              <small v-if="participant.precio_adquirido">Precio adquirido: {{ currency(participant.precio_adquirido) }}</small>
            </div>
          </div>
        </div>
        <label class="events-toggle events-publication"><input v-model="form.publicado" type="checkbox" :disabled="form.id && form.estado !== 'activo'">
          <span class="events-toggle-copy"><strong>Publicar en el portal</strong><small>La actividad aparecerá en el portal público cuando esté vigente.</small></span></label>
      </details>
      <details class="events-form-details" @toggle="keepEventSectionOpen"><summary>Público objetivo <small>Opcional · edad, género y aspirantes</small></summary><p>Define quiénes pueden inscribirse; seleccionarlos aquí no crea inscripciones.</p><div class="events-grid">
        <FormField label="Edad mínima"><input v-model.number="form.edad_min" type="number" min="0" max="150"></FormField>
        <FormField label="Edad máxima"><input v-model.number="form.edad_max" type="number" min="0" max="150"></FormField>
        <FormField label="Géneros permitidos" group hint="Sin selección se admiten todos los géneros.">
          <MultiChoice v-model="form.generos" :options="genderOptions" /></FormField>
        <label class="events-toggle"><input v-model="form.seleccion_individual" type="checkbox"><span class="events-toggle-copy"><strong>Selección individual</strong><small>Restringe la actividad a los integrantes elegidos.</small></span></label>
        <div v-if="form.seleccion_individual" class="events-span"><FormField label="Integrantes elegibles" group required hint="Busca y marca todas las personas que pueden inscribirse.">
          <input v-model="memberSearch" aria-label="Buscar integrantes elegibles" placeholder="Buscar nombre o documento" @input="findMembers">
          <MultiChoice v-model="form.elegibles" :options="eligibleOptions" empty-text="Busca integrantes activos para seleccionarlos." />
          <span class="multi-choice-count">{{ form.elegibles.length }} seleccionados</span></FormField></div>
      </div></details>
      <details v-if="form.tipo === 'recaudo' || !form.id" class="events-form-details events-initial-members" @toggle="keepEventSectionOpen"><summary>Participantes <small>Opcional · inscripción inmediata</small></summary><p>Quedarán inscritos al guardar. Deben cumplir los filtros del público objetivo.</p>
        <FormField label="Buscar integrantes"><input v-model="memberSearch" placeholder="Nombre o documento" @input="findMembers"></FormField>
        <FormField label="Inscribir ahora" group><MultiChoice v-model="form.inscritos_iniciales" :options="eligibleOptions" empty-text="Busca integrantes activos." /></FormField>
        <div v-if="form.fondo.modalidad === 'variable' && (form.tipo === 'recaudo' || form.financiacion !== 'gratis')" class="events-span space-y-3">
          <FormField v-for="id in form.inscritos_iniciales" :key="id" :label="`Precio de ${eligibleOptions.find(item => item.value === id)?.label || `Integrante #${id}`}`" required>
            <MoneyInput v-model="form.precios[id]" required /></FormField>
        </div>
      </details>
      <div class="member-dialog-actions">
        <button type="button" class="button" @click="eventDialog.close()">Cancelar</button>
        <button type="submit" class="button button-primary" :disabled="busy">Guardar {{ form.tipo }}</button></div></form></dialog>

    <dialog ref="policyDialog" class="member-dialog events-small-dialog"><form v-if="policy" class="access-card space-y-4" @submit.prevent="savePolicy">
      <div class="member-dialog-heading"><h3>Política de reserva</h3><button class="button" type="button" @click="policyDialog.close()">Cerrar</button></div>
      <p>Los cambios aplican a nuevas inscripciones. Cada reserva conserva su plazo original.</p>
      <FormField label="Modalidad" required><select v-model="policy.modalidad"><option value="inmediata">Inmediata</option>
        <option v-if="selected?.recaudo_id" value="minimo">Por abono mínimo</option>
        <option v-if="selected?.recaudo_id" value="temporal">Temporal</option></select></FormField>
      <FormField v-if="policy.modalidad !== 'inmediata'" label="Abono mínimo" required><MoneyInput v-model="policy.minimo" required /></FormField>
      <FormField v-if="policy.modalidad === 'temporal'" label="Plazo en horas" required><input v-model="policy.horas" type="number" min="1" max="8760" required></FormField>
      <FormField label="Motivo del cambio" required><input v-model="policy.motivo" required maxlength="1000"></FormField>
      <div class="member-dialog-actions"><button class="button" type="button" @click="policyDialog.close()">Cancelar</button>
        <button class="button button-primary" type="submit" :disabled="busy">Guardar política</button></div></form></dialog>

    <dialog ref="enrollmentDialog" class="member-dialog events-small-dialog"><form class="access-card space-y-4" @submit.prevent="enroll">
      <div class="member-dialog-heading"><h3>Inscripción manual</h3><button class="button" type="button" @click="enrollmentDialog.close()">Cerrar</button></div>
      <div class="events-member-search"><FormField label="Buscar integrante" required>
        <input v-model="enrollmentSearch" role="combobox" aria-autocomplete="list" aria-controls="event-member-matches"
          :aria-expanded="enrollmentResultsOpen" autocomplete="off" placeholder="Escribe el nombre o documento"
          required @input="findEnrollmentMembers" @keydown.esc="enrollmentResultsOpen = false">
      </FormField>
        <ul v-if="enrollmentResultsOpen" id="event-member-matches" class="events-member-matches" role="listbox">
          <li v-if="enrollmentSearching" class="events-member-hint">Buscando integrantes…</li>
          <li v-else-if="!enrollmentMatches.length" class="events-member-hint">No se encontraron coincidencias.</li>
          <li v-for="member in enrollmentMatches" :key="member.id" role="option" :aria-selected="false">
            <button type="button" @pointerdown.prevent="chooseEnrollmentMember(member)" @click="chooseEnrollmentMember(member)">{{ member.nombres }} {{ member.apellidos }} <small>{{ member.documento }}</small></button>
          </li>
        </ul>
      </div>
      <p v-if="enrollment.integrante_id" class="events-selected-member">Integrante seleccionado ✓</p>
      <p v-if="error" class="minor-modal-error" role="alert">{{ error }}</p>
      <FormField v-if="selectedFundMode === 'variable'" label="Precio individual" required><MoneyInput v-model="enrollment.precio" required /></FormField>
      <FormField label="Motivo" hint="Obligatorio si inscribes fuera del plazo."><textarea v-model="enrollment.motivo" maxlength="1000"></textarea></FormField>
      <div class="member-dialog-actions"><button class="button" type="button" @click="enrollmentDialog.close()">Cancelar</button>
        <button class="button button-primary" type="submit" :disabled="busy">Inscribir</button></div></form></dialog>

    <dialog ref="actionDialog" class="member-dialog events-small-dialog"><form class="access-card space-y-4" @submit.prevent="changeState">
      <div class="member-dialog-heading"><h3>{{ statuses[transition.estado] }} evento</h3><button class="button" type="button" @click="actionDialog.close()">Cerrar</button></div>
      <p v-if="transition.estado === 'cancelado'">La cancelación revoca códigos, cancela inscripciones y libera los cupos; se conserva el historial de abonos.</p>
      <FormField label="Motivo" required><input v-model="transition.motivo" required maxlength="1000"></FormField>
      <div class="member-dialog-actions"><button class="button" type="button" @click="actionDialog.close()">Volver</button>
        <button class="button button-primary" type="submit" :disabled="busy">Confirmar</button></div></form></dialog>
  </section>
</template>
