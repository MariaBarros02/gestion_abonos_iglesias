<script setup>
import { computed, onMounted, onUnmounted, ref } from 'vue'
import ActionNotice from './ActionNotice.vue'
import DataTable from './DataTable.vue'
import FormField from './FormField.vue'
import ImageUpload from './ImageUpload.vue'
import MoneyInput from './MoneyInput.vue'
import MultiChoice from './MultiChoice.vue'
import { formatMoney } from './money.js'

const emit = defineEmits(['session-ended'])
const events = ref([])
const funds = ref([])
const categories = ref([])
const members = ref([])
const memberSearch = ref('')
let searchTimer
const offset = ref(0)
const next = ref(null)
const selected = ref(null)
const detail = ref(null)
const enrollmentPage = ref(0)
const form = ref(null)
const fund = ref(null)
const policy = ref(null)
const simulation = ref({ compromiso: 0, abonado: 0, horas: 0 })
const enrollment = ref({ integrante_id: '', motivo: '' })
const transition = ref({ estado: '', motivo: '' })
const enrollmentChange = ref({ id: null, accion: '', motivo: '', horas: null })
const notice = ref('')
const error = ref('')
const busy = ref(false)
const eventDialog = ref(null)
const fundDialog = ref(null)
const policyDialog = ref(null)
const actionDialog = ref(null)
const enrollmentDialog = ref(null)
const columns = [
  { key: 'nombre', label: 'Evento' }, { key: 'fecha', label: 'Fecha' },
  { key: 'estado', label: 'Estado' }, { key: 'cupo', label: 'Cupos' },
  { key: 'actions', label: 'Acciones' },
]
const statuses = { borrador: 'Borrador', activo: 'Activo', finalizado: 'Finalizado', cancelado: 'Cancelado', archivado: 'Archivado' }
const reservationLabels = { inmediata: 'Inmediata', minimo: 'Por abono mínimo', temporal: 'Temporal' }
const genderOptions = [{ value: 'F', label: 'Femenino' }, { value: 'M', label: 'Masculino' }, { value: 'NR', label: 'Prefiere no responder' }]
const eligibleOptions = computed(() => {
  const choices = members.value.map(member => ({ value: member.id, label: `${member.nombres} ${member.apellidos} · ${member.documento}` }))
  for (const id of form.value?.elegibles || []) if (!choices.some(choice => choice.value === id)) choices.unshift({ value: id, label: `Integrante #${id} · seleccionado` })
  return choices
})
const currency = value => value == null ? '—' : `$ ${formatMoney(value)} COP`
const availableFunds = computed(() => [...funds.value, ...events.value.filter(e => e.recaudo_id).map(e => ({ id: e.recaudo_id, nombre: e.recaudo }))]
  .filter((f, index, all) => all.findIndex(x => x.id === f.id) === index))
const visibleEnrollments = computed(() => detail.value?.inscripciones?.slice(enrollmentPage.value * 10, enrollmentPage.value * 10 + 10) || [])
const preview = computed(() => {
  if (!selected.value || !policy.value) return ''
  const occupied = Number(selected.value.asegurados) + Number(selected.value.temporales)
  const available = selected.value.capacidad == null || occupied < selected.value.capacidad
  const minimum = Math.min(Number(policy.value.minimo || 0), Number(simulation.value.compromiso || Infinity))
  if (policy.value.modalidad === 'inmediata') return available ? 'Cupo asegurado al confirmar.' : 'Sin cupos disponibles.'
  if (policy.value.modalidad === 'minimo') return Number(simulation.value.abonado) >= minimum && available
    ? 'Cupo asegurado por el abono mínimo.' : 'Inscrito sin asegurar cupo.'
  if (!available) return 'Sin cupos disponibles.'
  return Number(simulation.value.horas) >= Number(policy.value.horas || 0) && Number(simulation.value.abonado) < minimum
    ? 'Reserva vencida; el cupo queda libre.' : 'Cupo temporal mientras transcurre el plazo.'
})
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
    }
    throw new Error(messages[String(detail)] || (Array.isArray(detail) ? 'Revisa los datos del formulario.' : String(detail)))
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
  const result = await api(`eventos?limite=10&offset=${page}`)
  events.value = result.items
  offset.value = page
  next.value = result.siguiente_offset
  if (selected.value) {
    selected.value = events.value.find(e => e.id === selected.value.id) || selected.value
    detail.value = await api(`eventos/${selected.value.id}`)
  }
}
async function catalogs() {
  const [fundList, categoryList, memberPage] = await Promise.all([
    api('recaudos/disponibles'), api('catalogos/categorias'), api('integrantes?limite=50&offset=0'),
  ])
  funds.value = fundList
  categories.value = categoryList.filter(x => x.activo)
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

function openEvent(event = null) {
  form.value = event ? {
    ...event, inicio: localDate(event.inicio), fin: localDate(event.fin),
    inscripcion_inicio: localDate(event.inscripcion_inicio), inscripcion_fin: localDate(event.inscripcion_fin),
    elegibles: [...(detail.value?.elegibles || [])], generos: [...(event.generos || [])],
  } : {
    id: null, nombre: '', descripcion: '', imagen: null, inicio: '', fin: '', inscripcion_inicio: '',
    inscripcion_fin: '', recaudo_id: '', capacidad: '', edad_min: '', edad_max: '',
    generos: [], elegibles: [], publico: false, publicado: false, autoinscripcion: false,
    seleccion_individual: false,
  }
  eventDialog.value?.showModal()
}
async function saveEvent() {
  await run(async () => {
    if (form.value.seleccion_individual && !form.value.elegibles.length) throw new Error('Selecciona al menos un integrante elegible.')
    const data = { ...form.value, inicio: toUtc(form.value.inicio), fin: toUtc(form.value.fin),
      inscripcion_inicio: toUtc(form.value.inscripcion_inicio), inscripcion_fin: toUtc(form.value.inscripcion_fin),
      recaudo_id: form.value.recaudo_id || null, capacidad: form.value.capacidad || null,
      edad_min: form.value.edad_min === '' ? null : form.value.edad_min,
      edad_max: form.value.edad_max === '' ? null : form.value.edad_max,
      publicado: form.value.id ? form.value.publicado : false,
    }
    const id = form.value.id
    await api(id ? `eventos/${id}` : 'eventos', id ? 'PUT' : 'POST', data)
    eventDialog.value.close()
    await load(0)
    await catalogs()
  })
}
function openFund() {
  fund.value = { nombre: '', descripcion: '', imagen: null, categoria_id: '', responsable_id: '',
    modalidad: 'fijo', precio: '', meta: '', inicio: '', fin: '', estado: 'borrador',
    publico: false, publicado: false, permanente: false }
  fundDialog.value?.showModal()
}
async function saveFund() {
  await run(async () => {
    const data = { ...fund.value, categoria_id: Number(fund.value.categoria_id),
      responsable_id: fund.value.responsable_id || null,
      precio: fund.value.modalidad === 'fijo' ? fund.value.precio : null,
      meta: fund.value.meta || null, inicio: toUtc(fund.value.inicio), fin: toUtc(fund.value.fin) }
    const created = await api('recaudos', 'POST', data)
    fundDialog.value.close()
    await catalogs()
    if (form.value) form.value.recaudo_id = created.id
  })
}
async function choose(event) {
  busy.value = true
  error.value = ''
  try {
    selected.value = event
    detail.value = await api(`eventos/${event.id}`)
    enrollmentPage.value = 0
    policy.value = { modalidad: detail.value.politica?.modalidad || 'inmediata',
      minimo: detail.value.politica?.minimo || '', horas: detail.value.politica?.horas || '', motivo: '' }
    simulation.value = { compromiso: Number(event.recaudo_id ? funds.value.find(f => f.id === event.recaudo_id)?.precio || 0 : 0), abonado: 0, horas: 0 }
    notice.value = ''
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
    await api(`eventos/${selected.value.id}/inscripciones`, 'POST', enrollment.value)
    enrollmentDialog.value.close()
    enrollment.value = { integrante_id: '', motivo: '' }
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
onUnmounted(() => clearTimeout(searchTimer))
</script>

<template>
  <section class="events-panel space-y-4" :aria-busy="busy">
    <header class="events-heading"><div><h2>Eventos</h2><p>Organiza inscripciones, cupos y reservas.</p></div>
      <div class="events-actions"><button class="button" type="button" @click="openFund">Crear recaudo</button>
        <button class="button button-primary" type="button" @click="openEvent()">Crear evento</button></div></header>
    <ActionNotice v-if="notice" code="saved">{{ notice }}</ActionNotice>
    <ActionNotice v-if="error" code="sessionFailed">{{ error }}</ActionNotice>
    <div class="info-panel access-card"><DataTable :columns="columns" :rows="events" :offset="offset" :next="next" :busy="busy"
      :page-size="10" empty-label="Todavía no hay eventos. Crea el primero para comenzar." @page="changePage">
      <template #nombre="{ row }"><strong>{{ row.nombre }}</strong><small v-if="row.recaudo" class="events-muted">Recaudo: {{ row.recaudo }}</small></template>
      <template #fecha="{ row }">{{ dateLabel(row.inicio) }}</template>
      <template #estado="{ row }"><span class="events-badge">{{ statuses[row.estado] }}</span></template>
      <template #cupo="{ row }">{{ row.capacidad == null ? 'Sin límite' : `${row.asegurados + row.temporales} / ${row.capacidad}` }}</template>
      <template #actions="{ row }"><button type="button" class="button" @click="choose(row)">Ver detalles</button></template>
    </DataTable></div>

    <template v-if="selected && detail">
      <section class="info-panel access-card space-y-4">
        <div class="events-heading"><div><h3>{{ selected.nombre }} · {{ selected.capacidad == null ? 'Sin límite' : `${selected.capacidad} cupos` }}</h3>
          <p>{{ dateLabel(selected.inicio) }} – {{ dateLabel(selected.fin) }} · {{ statuses[selected.estado] }}</p></div>
          <div class="events-actions"><button class="button" type="button" @click="openEvent(selected)">Editar</button>
            <button v-if="selected.estado === 'borrador'" class="button button-primary" type="button" @click="openAction('activo')">Activar</button>
            <button v-if="selected.estado === 'activo'" class="button" type="button" @click="openAction('finalizado')">Finalizar</button>
            <button v-if="['borrador', 'activo'].includes(selected.estado)" class="button" type="button" @click="openAction('cancelado')">Cancelar</button>
            <button v-if="['finalizado', 'cancelado'].includes(selected.estado)" class="button" type="button" @click="openAction('archivado')">Archivar</button></div></div>
        <div class="events-stats"><div><small>Inscritos</small><strong>{{ selected.inscritos }}</strong></div>
          <div><small>Asegurados</small><strong>{{ selected.asegurados }}</strong></div>
          <div><small>Temporales</small><strong>{{ selected.temporales }}</strong></div>
          <div><small>Disponibles</small><strong>{{ selected.disponibles ?? '∞' }}</strong></div></div>
        <div class="events-progress" v-if="selected.capacidad"><span :style="{ width: `${Math.min(100, 100 * (Number(selected.asegurados) + Number(selected.temporales)) / selected.capacidad)}%` }"></span></div>
        <div class="events-actions"><button class="button" type="button" :disabled="selected.estado !== 'activo'" @click="enrollmentDialog.showModal()">Inscripción manual</button>
          <button class="button" type="button" :disabled="!['activo', 'borrador'].includes(selected.estado)" @click="policyDialog.showModal()">Política de reserva</button>
          <span class="events-muted">{{ reservationLabels[detail.politica?.modalidad] || 'Inmediata' }}</span></div>
        <div class="data-table-scroll"><table class="data-table"><thead><tr><th>Integrante</th><th>Inscripción</th><th>Cupo</th><th>Pago</th><th>Acciones</th></tr></thead>
          <tbody><tr v-for="item in visibleEnrollments" :key="item.id"><td>{{ item.nombre }}<small class="events-muted">{{ item.documento }}</small></td>
            <td>{{ item.estado }}</td><td><span class="events-badge">{{ item.cupo }}</span></td>
            <td>{{ currency(item.abonado) }} / {{ currency(item.compromiso) }}</td>
            <td><div v-if="item.estado === 'activa'" class="events-actions">
              <button class="button" type="button" @click="enrollmentChange = { id: item.id, accion: 'cancelar', motivo: '', horas: null }">Cancelar</button>
              <button v-if="item.cupo === 'temporal'" class="button" type="button" @click="enrollmentChange = { id: item.id, accion: 'ampliar', motivo: '', horas: 24 }">Ampliar plazo</button>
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
    </template>

    <dialog ref="eventDialog" class="member-dialog" @close="form = null"><form v-if="form" class="access-card space-y-4" @submit.prevent="saveEvent">
      <div class="member-dialog-heading"><h3>{{ form.id ? 'Editar evento' : 'Crear evento' }}</h3><button class="button" type="button" @click="eventDialog.close()">Cerrar</button></div>
      <div class="events-grid">
        <FormField label="Nombre" required><input v-model="form.nombre" required maxlength="160"></FormField>
        <FormField label="Descripción"><textarea v-model="form.descripcion" rows="2" maxlength="10000"></textarea></FormField>
        <FormField label="Imagen"><ImageUpload v-model="form.imagen" /></FormField>
        <FormField label="Tipo de evento" required><select v-model="form.recaudo_id"><option value="">Gratuito, sin recaudo</option>
          <option v-for="item in availableFunds" :key="item.id" :value="item.id">De pago · {{ item.nombre }}</option></select></FormField>
        <FormField label="Inicio del evento" required><input v-model="form.inicio" type="datetime-local" required></FormField>
        <FormField label="Fin del evento" required><input v-model="form.fin" type="datetime-local" required></FormField>
        <FormField label="Inicio de inscripciones" required><input v-model="form.inscripcion_inicio" type="datetime-local" required></FormField>
        <FormField label="Fin de inscripciones" required><input v-model="form.inscripcion_fin" type="datetime-local" required></FormField>
        <FormField label="Capacidad" hint="Sin límite si se deja vacío."><input v-model.number="form.capacidad" type="number" min="1"></FormField>
        <FormField label="Edad mínima"><input v-model.number="form.edad_min" type="number" min="0" max="150"></FormField>
        <FormField label="Edad máxima"><input v-model.number="form.edad_max" type="number" min="0" max="150"></FormField>
        <FormField label="Géneros permitidos" group hint="Sin selección se admiten todos los géneros.">
          <MultiChoice v-model="form.generos" :options="genderOptions" /></FormField>
        <label class="events-toggle"><input v-model="form.autoinscripcion" type="checkbox"><span class="events-toggle-copy"><strong>Permitir autoinscripción</strong><small>Los integrantes podrán registrarse con un código vigente.</small></span></label>
        <label class="events-toggle"><input v-model="form.seleccion_individual" type="checkbox"><span class="events-toggle-copy"><strong>Selección individual</strong><small>Restringe el evento a los integrantes elegidos.</small></span></label>
        <div v-if="form.seleccion_individual" class="events-span"><FormField label="Integrantes elegibles" group required hint="Busca y marca todas las personas que pueden inscribirse.">
          <input v-model="memberSearch" aria-label="Buscar integrantes elegibles" placeholder="Buscar nombre o documento" @input="findMembers">
          <MultiChoice v-model="form.elegibles" :options="eligibleOptions" empty-text="Busca integrantes activos para seleccionarlos." />
          <span class="multi-choice-count">{{ form.elegibles.length }} seleccionados</span></FormField></div>
        <label class="events-toggle"><input v-model="form.publico" type="checkbox" @change="!form.publico && (form.publicado = false)">
          <span class="events-toggle-copy"><strong>Visible públicamente</strong><small>Permite mostrar el evento en el portal.</small></span></label>
        <label v-if="form.id" class="events-toggle"><input v-model="form.publicado" type="checkbox" :disabled="!form.publico || selected?.estado !== 'activo'">
          <span class="events-toggle-copy"><strong>Publicar evento</strong><small>Requiere que esté activo y visible.</small></span></label>
      </div>
      <div class="member-dialog-actions"><button type="button" class="button" @click="openFund">Crear recaudo asociado</button>
        <button type="button" class="button" @click="eventDialog.close()">Cancelar</button>
        <button type="submit" class="button button-primary" :disabled="busy">Guardar evento</button></div></form></dialog>

    <dialog ref="fundDialog" class="member-dialog" @close="fund = null"><form v-if="fund" class="access-card space-y-4" @submit.prevent="saveFund">
      <div class="member-dialog-heading"><h3>Crear recaudo asociado</h3><button type="button" class="button" @click="fundDialog.close()">Cerrar</button></div>
      <div class="events-grid">
        <FormField label="Nombre" required><input v-model="fund.nombre" required maxlength="160"></FormField>
        <FormField label="Descripción"><textarea v-model="fund.descripcion" rows="2"></textarea></FormField>
        <FormField label="Imagen"><ImageUpload v-model="fund.imagen" /></FormField>
        <FormField label="Categoría" required><select v-model="fund.categoria_id" required><option value="" disabled>Seleccionar categoría</option>
          <option v-for="c in categories" :key="c.id" :value="c.id">{{ c.nombre }}</option></select></FormField>
        <FormField label="Modalidad" required><select v-model="fund.modalidad" required><option value="fijo">Fijo único</option><option value="escalonado">Fijo escalonado</option>
          <option value="variable">Variable individual</option><option value="voluntario">Voluntario</option></select></FormField>
        <FormField v-if="fund.modalidad === 'fijo'" label="Precio único" required><MoneyInput v-model="fund.precio" required /></FormField>
        <FormField label="Meta"><MoneyInput v-model="fund.meta" /></FormField>
        <FormField label="Inicio"><input v-model="fund.inicio" type="datetime-local"></FormField>
        <FormField label="Fin"><input v-model="fund.fin" type="datetime-local"></FormField>
        <FormField label="Responsable"><select v-model="fund.responsable_id"><option value="">Sin asignar</option>
          <option v-for="m in members" :key="m.id" :value="m.id">{{ m.nombres }} {{ m.apellidos }}</option></select></FormField>
        <FormField label="Estado" required><select v-model="fund.estado" required><option value="borrador">Borrador</option><option value="activo">Activo</option></select></FormField>
        <label class="events-toggle events-span"><input v-model="fund.publico" type="checkbox">
          <span class="events-toggle-copy"><strong>Visible públicamente</strong><small>El recaudo aparecerá en el portal cuando se publique.</small></span></label>
      </div>
      <div class="member-dialog-actions"><button class="button" type="button" @click="fundDialog.close()">Cancelar</button>
        <button class="button button-primary" type="submit" :disabled="busy">Crear recaudo</button></div></form></dialog>

    <dialog ref="policyDialog" class="member-dialog events-small-dialog"><form v-if="policy" class="access-card space-y-4" @submit.prevent="savePolicy">
      <div class="member-dialog-heading"><h3>Política de reserva</h3><button class="button" type="button" @click="policyDialog.close()">Cerrar</button></div>
      <p>Los cambios aplican a nuevas inscripciones. Cada reserva conserva su plazo original.</p>
      <FormField label="Modalidad" required><select v-model="policy.modalidad"><option value="inmediata">Inmediata</option>
        <option v-if="selected?.recaudo_id" value="minimo">Por abono mínimo</option>
        <option v-if="selected?.recaudo_id" value="temporal">Temporal</option></select></FormField>
      <FormField v-if="policy.modalidad !== 'inmediata'" label="Abono mínimo" required><MoneyInput v-model="policy.minimo" required /></FormField>
      <FormField v-if="policy.modalidad === 'temporal'" label="Plazo en horas" required><input v-model="policy.horas" type="number" min="1" max="8760" required></FormField>
      <FormField label="Motivo del cambio" required><input v-model="policy.motivo" required maxlength="1000"></FormField>
      <section class="events-simulation"><h4>Simular una inscripción</h4>
        <div class="events-grid"><FormField label="Compromiso"><MoneyInput v-model="simulation.compromiso" allow-zero /></FormField>
          <FormField label="Abonado"><MoneyInput v-model="simulation.abonado" allow-zero /></FormField>
          <FormField v-if="policy.modalidad === 'temporal'" label="Horas transcurridas"><input v-model.number="simulation.horas" type="number" min="0"></FormField></div>
        <p class="events-preview" role="status">{{ preview }}</p></section>
      <div class="member-dialog-actions"><button class="button" type="button" @click="policyDialog.close()">Cancelar</button>
        <button class="button button-primary" type="submit" :disabled="busy">Guardar política</button></div></form></dialog>

    <dialog ref="enrollmentDialog" class="member-dialog events-small-dialog"><form class="access-card space-y-4" @submit.prevent="enroll">
      <div class="member-dialog-heading"><h3>Inscripción manual</h3><button class="button" type="button" @click="enrollmentDialog.close()">Cerrar</button></div>
      <FormField label="Buscar integrante"><input v-model="memberSearch" placeholder="Nombre o documento" @input="findMembers"></FormField>
      <FormField label="Integrante" required><select v-model="enrollment.integrante_id" required><option value="">Seleccionar integrante</option>
        <option v-for="m in members" :key="m.id" :value="m.id">{{ m.nombres }} {{ m.apellidos }} · {{ m.documento }}</option></select></FormField>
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
