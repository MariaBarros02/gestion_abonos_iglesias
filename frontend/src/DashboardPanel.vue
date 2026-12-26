<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import ActionNotice from './ActionNotice.vue'
import TablePagination from './TablePagination.vue'
import { humanLabel } from './analyticsLabels.js'
import { cop, periodOptions, periodRange, ratio, shortDate } from './analytics.js'

const emit = defineEmits(['session-ended'])
const section = ref('resumen')
const period = ref('este_mes')
const zone = ref('America/Bogota')
const range = ref(periodRange('este_mes'))
const loading = ref(false)
const failed = ref('')
const data = ref(null)
const tabs = [
  { id: 'resumen', label: 'Resumen general' },
  { id: 'eventos', label: 'Eventos' },
  { id: 'recaudos', label: 'Recaudos' },
  { id: 'abonos', label: 'Abonos' },
]
let sequence = 0
const kpis = computed(() => data.value?.kpis || {})
const events = computed(() => data.value?.eventos || [])
const funds = computed(() => data.value?.recaudos || [])
const timeline = computed(() => (data.value?.evolucion || []).slice(-5))
const eventsOffset = ref(0)
const fundsOffset = ref(0)
const abonosOffset = ref(0)
const ten = 10
const eventsPage = computed(() => events.value.slice(eventsOffset.value, eventsOffset.value + ten))
const fundsPage = computed(() => funds.value.slice(fundsOffset.value, fundsOffset.value + ten))
const abonosPage = computed(() => (data.value?.recientes || []).slice(abonosOffset.value, abonosOffset.value + ten))
const eventColumns = [ {key:'nombre',label:'Evento',class:'analytics-name'}, {key:'estado',label:'Estado'},
  {key:'inscritos',label:'Inscritos'}, {key:'ocupados',label:'Ocupados'}, {key:'capacidad',label:'Capacidad'},
  {key:'disponibles',label:'Disponibles'}, {key:'periodo_neto',label:'Recaudado · periodo'}, {key:'pendiente',label:'Pendiente · actual'} ]
const fundColumns = [ {key:'nombre',label:'Recaudo',class:'analytics-name'}, {key:'categoria',label:'Categoría'},
  {key:'estado',label:'Estado'}, {key:'modalidad',label:'Modalidad'}, {key:'periodo_neto',label:'Recaudado · periodo'},
  {key:'compromiso',label:'Compromiso · actual'}, {key:'pendiente',label:'Pendiente · actual'}, {key:'meta',label:'Meta'} ]
const movementColumns = [ {key:'fecha',label:'Fecha'}, {key:'recaudo',label:'Recaudo',class:'analytics-name'},
  {key:'tipo',label:'Movimiento'}, {key:'monto',label:'Importe'}, {key:'medio',label:'Medio'} ]
const toReport = () => {
  const q = new URLSearchParams({desde:range.value.desde,hasta:range.value.hasta,tipo:'recaudacion_periodo'})
  location.assign(`/admin/reportes?${q}`)
}
const categories = computed(() => data.value?.categorias || [])
const currency = value => cop(value, data.value?.moneda || 'COP')
const formatInt = n => Number(n || 0).toLocaleString('es-CO')
const percentages = computed(() => {
  const values = timeline.value.map(item => Number(item.neto || 0))
  const max = Math.max(1, ...values.map(v => Math.abs(v)))
  return timeline.value.map((item, index) => ({
    ...item, x: timeline.value.length < 2 ? 50 : 5 + 90 * index / (timeline.value.length - 1),
    y: 50 - (Number(item.neto || 0) / max) * 40,
  }))
})
const showNet = ref(true)
const showReceived = ref(false)
const showRefund = ref(false)
const seriesScale = computed(() => Math.max(1,...timeline.value.flatMap(item =>
  [item.neto,item.recibido,item.devuelto].map(v => Math.abs(Number(v || 0))))))
const axisTicks = computed(() => [1,.5,0,-.5,-1].map(i => seriesScale.value * i))
const axisLabel = amount => {
  const magnitude = Math.abs(amount)
  if (magnitude >= 1000000) return `$ ${(amount/1000000).toLocaleString('es-CO',{maximumFractionDigits:1})} M`
  if (magnitude >= 1000) return `$ ${(amount/1000).toLocaleString('es-CO',{maximumFractionDigits:1})} mil`
  return currency(amount)
}
const makePoints = key => percentages.value.map(item =>
  `${item.x},${50 - (Number(item[key] || 0)/seriesScale.value)*40}`).join(' ')
const points = computed(() => makePoints('neto'))
const receivedPoints = computed(() => makePoints('recibido'))
const refundPoints = computed(() => makePoints('devuelto'))
const categoryTotal = computed(() => categories.value.reduce((sum, item) => sum + Math.max(0, Number(item.neto || 0)), 0))
const categoryDonut = computed(() => {
  if (!categoryTotal.value || categories.value.some(item => Number(item.neto) < 0)) return null
  const ordered = [...categories.value].sort((x,y) => Number(y.neto) - Number(x.neto))
  const leading = ordered.slice(0,5).map(item => ({ name:item.categoria, value:Number(item.neto) }))
  if (ordered.length > 5) leading.push({ name:'Otros',
    value:ordered.slice(5).reduce((sum,item) => sum + Number(item.neto), 0) })
  const palette = ['var(--brand-primary)', 'var(--brand-secondary)', '#15803d', '#b45309', '#64748b', '#7c3aed']
  let start = 0
  const legend = leading.map((item,index) => {
    const end = start + (100 * item.value / categoryTotal.value)
    const entry = { ...item, color:palette[index], start, end }
    start = end
    return entry
  })
  return { background:'conic-gradient(' + legend.map(item =>
    `${item.color} ${item.start}% ${item.end}%`).join(',') + ')', legend }
})
const nextEvents = computed(() => [...events.value].filter(e => e.estado === 'activo' && new Date(e.inicio) >= new Date())
  .sort((a,b) => new Date(a.inicio) - new Date(b.inicio)).slice(0, 6))
const attention = computed(() => events.value.filter(e => e.estado === 'activo' && e.capacidad != null &&
  Number(e.disponibles) <= Math.max(1, Math.ceil(Number(e.capacidad) * 0.1))).slice(0,5))

async function load() {
  if (!range.value.desde || !range.value.hasta || range.value.desde > range.value.hasta) {
    failed.value = 'Selecciona un periodo válido.'
    return
  }
  const current = ++sequence
  loading.value = true
  failed.value = ''
  try {
    const query = new URLSearchParams(range.value)
    const response = await fetch('/api/v1/admin/dashboard?' + query)
    if (response.status === 401 || response.status === 403) {
      emit('session-ended')
      return
    }
    if (!response.ok) throw new Error('No se pudieron consultar los indicadores.')
    const result = await response.json()
    if (current === sequence) {
      eventsOffset.value = 0
      fundsOffset.value = 0
      abonosOffset.value = 0
      data.value = result
      if (result.zona && result.zona !== zone.value) {
        zone.value = result.zona
        if (period.value !== 'personalizado') range.value = periodRange(period.value, new Date(), zone.value)
      }
    }
  } catch (e) {
    if (current === sequence) failed.value = e.message
  } finally {
    if (current === sequence) loading.value = false
  }
}
watch(period, value => { if (value !== 'personalizado') range.value = periodRange(value, new Date(), zone.value) })
watch(range, () => load(), { deep: true })
onMounted(load)
</script>

<template>
  <div class="analytics-shell" :aria-busy="loading">
    <header class="analytics-header">
      <div>
        <h2>Dashboard</h2>
        <p class="analytics-subtitle">Situación económica y operativa de la institución</p>
      </div>
      <div class="analytics-period">
        <label for="dashboard-period">Periodo</label>
        <select id="dashboard-period" v-model="period">
          <option v-for="item in periodOptions" :key="item.value" :value="item.value">{{ item.label }}</option>
        </select>
        <button class="button button-secondary" type="button" :disabled="loading" @click="load">Actualizar</button>
      </div>
    </header>
    <div v-if="period === 'personalizado'" class="analytics-range">
      <label>Desde <input v-model="range.desde" type="date" :max="range.hasta" /></label>
      <label>Hasta <input v-model="range.hasta" type="date" :min="range.desde" /></label>
    </div>
    <p class="analytics-dates">Movimientos del {{ range.desde }} al {{ range.hasta }} · Los saldos y estados indican la situación actual.</p>
    <ActionNotice v-if="failed" code="sessionFailed">{{ failed }}</ActionNotice>
    <div v-if="loading && !data" class="analytics-skeleton" role="status">Cargando indicadores…</div>
    <template v-if="data">
      <div class="analytics-tabs" role="tablist" aria-label="Vistas del Dashboard">
        <button v-for="tab in tabs" :key="tab.id" type="button" role="tab"
          :aria-selected="section === tab.id" :class="{ selected: section === tab.id }"
          @click="section = tab.id">{{ tab.label }}</button>
      </div>
      <section v-if="section === 'resumen'">
        <div class="analytics-kpis">
          <a class="analytics-kpi" href="/admin/reportes"><span>Recaudado neto · periodo</span><strong>{{ currency(kpis.recaudado_neto) }}</strong><small>Ingresos menos anulaciones y devoluciones; sin traslados internos.</small></a>
          <a class="analytics-kpi" href="/admin/reportes"><span>Saldo pendiente · actual</span><strong>{{ currency(kpis.pendiente_actual) }}</strong><small>Compromisos activos sin cubrir.</small></a>
          <a class="analytics-kpi" href="/admin/pastoral/eventos"><span>Recaudos activos · actual</span><strong>{{ formatInt(kpis.recaudos_activos) }}</strong></a>
          <a class="analytics-kpi" href="/admin/pastoral/eventos"><span>Eventos activos · actual</span><strong>{{ formatInt(kpis.eventos_activos) }}</strong></a>
        </div>
        <div class="analytics-main-grid">
          <section class="analytics-card analytics-card-wide">
            <div class="analytics-card-head"><h3>Evolución del recaudo neto</h3><button class="button button-secondary" type="button" @click="toReport">Ver más</button></div>
            <p class="analytics-note">Últimos cinco días con movimientos dentro del periodo · fecha efectiva de recepción o ajuste.</p>
            <div v-if="!timeline.length" class="analytics-empty">No existen movimientos para el periodo seleccionado.</div>
            <template v-else>
              <div class="analytics-chart-with-axis">
              <div class="analytics-y-ticks" aria-label="Escala monetaria"><span v-for="(tick,i) in axisTicks" :key="i">{{ axisLabel(tick) }}</span></div>
              <svg class="analytics-line" viewBox="0 0 100 100" preserveAspectRatio="none" role="img" aria-label="Evolución diaria del recaudo neto, disponible en tabla de datos">
                <line v-for="line in [10,30,50,70,90]" :key="line" x1="0" :y1="line" x2="100" :y2="line" stroke="currentColor" opacity=".14" stroke-dasharray="2 2" />
                <polyline v-if="showNet" :points="points" fill="none" stroke="var(--brand-primary)" stroke-width="1.7" vector-effect="non-scaling-stroke" />
                <polyline v-if="showReceived" :points="receivedPoints" fill="none" stroke="#15803d" stroke-width="1.3" vector-effect="non-scaling-stroke" />
                <polyline v-if="showRefund" :points="refundPoints" fill="none" stroke="#b91c1c" stroke-width="1.3" vector-effect="non-scaling-stroke" />
                <circle v-if="showNet" v-for="item in percentages" :key="item.dia" :cx="item.x"
                  :cy="50 - Number(item.neto || 0)/seriesScale * 40" r=".9" fill="var(--brand-secondary)">
                  <title>{{ item.dia }}: {{ currency(item.neto) }}</title>
                </circle>
              </svg></div>
              <div class="analytics-chart-foot"><span>{{ timeline[0]?.dia }}</span><span>{{ timeline[timeline.length-1]?.dia }}</span></div>
              <div class="analytics-series" role="group" aria-label="Series financieras">
                <label><input v-model="showNet" type="checkbox" /><span class="analytics-series-dot analytics-series-net"></span>Recaudo neto</label>
                <label><input v-model="showReceived" type="checkbox" /><span class="analytics-series-dot analytics-series-received"></span>Abonos recibidos</label>
                <label><input v-model="showRefund" type="checkbox" /><span class="analytics-series-dot analytics-series-refund"></span>Devoluciones</label>
              </div>
              <details class="analytics-data-details"><summary>Consultar los cinco valores diarios</summary>
                <div class="analytics-table-scroll"><table><thead><tr><th>Fecha</th><th>Recibido</th><th>Devuelto</th><th>Neto</th></tr></thead>
                <tbody><tr v-for="item in timeline" :key="item.dia"><td>{{ item.dia }}</td><td>{{ currency(item.recibido || 0) }}</td><td>{{ currency(item.devuelto || 0) }}</td><td>{{ currency(item.neto) }}</td></tr></tbody></table></div>
              </details>
            </template>
          </section>
          <section class="analytics-card">
            <div class="analytics-card-head"><h3>Recaudación por categoría</h3><small>Periodo seleccionado</small></div>
            <div v-if="!categories.length" class="analytics-empty">No hay categorías con movimientos en el periodo.</div>
            <div v-else-if="categoryDonut" class="analytics-donut-layout">
              <div class="analytics-donut" :style="{ background:categoryDonut.background }"
                role="img" aria-label="Distribución del recaudo neto por categoría, detalle en la leyenda">
                <div class="analytics-donut-hole"><strong>{{ currency(categoryTotal) }}</strong><small>Total del periodo</small></div>
              </div>
              <ul class="analytics-donut-legend">
                <li v-for="(item,index) in categoryDonut.legend" :key="index">
                  <span class="analytics-legend-dot" :style="{ background:item.color }"></span>
                  <span>{{ item.name }}</span><strong>{{ currency(item.value) }}</strong>
                </li>
              </ul>
            </div>
            <div v-else class="analytics-bars">
              <div v-for="item in categories" :key="item.categoria_id" class="analytics-bar-row">
                <div class="analytics-bar-label"><strong>{{ item.categoria }}</strong><span>{{ currency(item.neto) }}</span></div>
                <div class="analytics-track"><span :style="{ width: `${Math.min(100, ratio(Math.max(0,Number(item.neto)),categoryTotal) || 0)}%` }"></span></div>
              </div>
              <p class="analytics-note" v-if="categories.some(i => Number(i.neto) < 0)">Se representan los valores netos positivos; las categorías negativas se muestran en sus cifras exactas.</p>
            </div>
          </section>
        </div>
        <div class="analytics-main-grid">
          <section class="analytics-card"><h3>Compromisos cubiertos y pendientes · estado actual</h3>
            <p class="analytics-note">Valores comprometidos, no precios configurados.</p>
            <div class="analytics-bars" v-if="funds.some(f => Number(f.compromiso)>0)">
              <div v-for="f in funds.filter(f => Number(f.compromiso)>0).slice(0,6)" :key="f.id" class="analytics-bar-row">
                <div class="analytics-bar-label"><strong>{{ f.nombre }}</strong><span>Pendiente {{ currency(f.pendiente) }}</span></div>
                <div class="analytics-stack">
                  <span class="analytics-stack-paid" :style="{ width: `${Math.min(100,Math.max(0,ratio(Math.max(0,Number(f.compromiso)-Number(f.pendiente)),f.compromiso) || 0))}%` }"></span>
                  <span class="analytics-stack-pending" :style="{ width: `${Math.min(100,Math.max(0,ratio(f.pendiente,f.compromiso) || 0))}%` }"></span>
                </div>
                <small>Compromiso {{ currency(f.compromiso) }} · Excedente {{ currency(f.excedente) }}</small>
              </div>
            </div>
            <p v-else class="analytics-empty">No existen compromisos activos con precio definido.</p>
          </section>
          <section class="analytics-card"><h3>Cupos de eventos · estado actual</h3>
            <div class="analytics-bars" v-if="events.some(e => e.estado==='activo')">
              <div v-for="e in events.filter(e => e.estado==='activo').slice(0,6)" :key="e.id" class="analytics-bar-row">
                <div class="analytics-bar-label"><strong>{{ e.nombre }}</strong><span>{{ e.capacidad == null ? 'Sin límite' : `${e.ocupados} / ${e.capacidad} cupos` }}</span></div>
                <div v-if="e.capacidad != null" class="analytics-stack">
                  <span class="analytics-stack-paid" :style="{width: `${Math.min(100,ratio(e.asegurados,e.capacidad) || 0)}%` }"></span>
                  <span class="analytics-stack-pending" :style="{width: `${Math.min(100,ratio(e.temporales,e.capacidad) || 0)}%` }"></span>
                </div>
                <small>{{ e.inscritos }} inscripciones activas · {{ e.sin_cupo }} sin cupo</small>
              </div>
            </div><p v-else class="analytics-empty">No existen eventos activos.</p>
          </section>
        </div>
        <div class="analytics-main-grid">
          <section class="analytics-card"><h3>Metas de recaudo</h3>
            <div class="analytics-bars" v-if="funds.some(f => Number(f.meta) > 0)">
              <div v-for="fund in funds.filter(f => Number(f.meta) > 0).slice(0,8)" :key="fund.id" class="analytics-bar-row">
                <div class="analytics-bar-label"><strong>{{ fund.nombre }}</strong><span>{{ currency(fund.acumulado_neto) }} / {{ currency(fund.meta) }}</span></div>
                <div class="analytics-track"><span :style="{ width: `${Math.min(100,Math.max(0,ratio(fund.acumulado_neto,fund.meta) || 0))}%` }"></span></div>
                <small>{{ (ratio(fund.acumulado_neto,fund.meta) || 0).toFixed(1) }}% alcanzado</small>
              </div>
            </div><p v-else class="analytics-empty">No hay metas configuradas.</p>
          </section>
          <section class="analytics-card"><h3>Próximos eventos</h3>
            <ul v-if="nextEvents.length" class="analytics-simple-list">
              <li v-for="item in nextEvents" :key="item.id"><strong>{{ item.nombre }}</strong><span>{{ shortDate(item.inicio) }}</span></li>
            </ul><p v-else class="analytics-empty">No hay próximos eventos activos.</p>
            <h4>Atención</h4><p v-if="!attention.length" class="analytics-empty">No hay eventos próximos a completar sus cupos.</p>
            <ul v-else class="analytics-simple-list"><li v-for="item in attention" :key="item.id">{{ item.nombre }} · {{ item.disponibles }} cupos disponibles</li></ul>
          </section>
        </div>
      </section>
      <section v-if="section === 'eventos'" class="analytics-card">
        <div class="analytics-card-head"><h3>Ocupación de eventos</h3><a href="/admin/pastoral/eventos">Abrir gestión de eventos</a></div>
        <p class="analytics-note">Inscripciones activas y cupos ocupados no siempre representan el mismo conjunto.</p>
        <div v-if="!events.length" class="analytics-empty">Todavía no hay eventos.</div>
        <div v-else class="analytics-table-scroll"><table><thead><tr><th>Evento</th><th>Estado</th><th>Inscritos</th><th>Ocupados</th><th>Capacidad</th><th>Disponibles</th><th>Recaudado · periodo</th><th>Pendiente · actual</th></tr></thead>
          <tbody><tr v-for="e in eventsPage" :key="e.id"><td class="analytics-name">{{ e.nombre }}</td><td>{{ humanLabel(e.estado, 'estado') }}</td><td>{{ e.inscritos }}</td><td>{{ e.ocupados }}</td><td>{{ e.capacidad ?? 'Sin límite' }}</td><td>{{ e.disponibles ?? 'Sin límite' }}</td><td>{{ e.recaudo_id ? currency(e.periodo_neto) : 'No aplica' }}</td><td>{{ e.recaudo_id ? currency(e.pendiente) : 'No aplica' }}</td></tr></tbody></table></div>
        <TablePagination v-if="events.length > ten" :offset="eventsOffset" :total="events.length"
          :page-size="ten" :visible-count="eventsPage.length" @page="eventsOffset = $event" />
      </section>
      <section v-if="section === 'recaudos'" class="analytics-card">
        <div class="analytics-card-head"><h3>Recaudos y compromisos</h3><a href="/admin/reportes">Consultar reportes</a></div>
        <div v-if="!funds.length" class="analytics-empty">Todavía no hay recaudos.</div>
        <div v-else class="analytics-table-scroll"><table><thead><tr><th>Recaudo</th><th>Categoría</th><th>Estado</th><th>Modalidad</th><th>Recibido neto · periodo</th><th>Compromiso · actual</th><th>Pendiente · actual</th><th>Meta</th></tr></thead>
          <tbody><tr v-for="f in fundsPage" :key="f.id"><td class="analytics-name">{{ f.nombre }}</td><td>{{ f.categoria }}</td><td>{{ humanLabel(f.estado, 'estado') }}</td><td>{{ humanLabel(f.modalidad, 'modalidad') }}</td><td>{{ currency(f.periodo_neto) }}</td><td>{{ currency(f.compromiso) }}</td><td>{{ currency(f.pendiente) }}</td><td>{{ f.meta == null ? 'Sin meta' : currency(f.meta) }}</td></tr></tbody></table></div>
        <TablePagination v-if="funds.length > ten" :offset="fundsOffset" :total="funds.length"
          :page-size="ten" :visible-count="fundsPage.length" @page="fundsOffset = $event" />
      </section>
      <section v-if="section === 'abonos'">
        <div class="analytics-kpis"><div class="analytics-kpi"><span>Recibido · periodo</span><strong>{{ currency(kpis.recibido) }}</strong></div>
          <div class="analytics-kpi"><span>Devuelto · periodo</span><strong>{{ currency(kpis.devuelto) }}</strong></div>
          <div class="analytics-kpi"><span>Abonos registrados</span><strong>{{ formatInt(kpis.abonos) }}</strong></div>
          <div class="analytics-kpi"><span>Anulaciones</span><strong>{{ formatInt(kpis.anulaciones) }}</strong></div></div>
        <section class="analytics-card"><div class="analytics-card-head"><h3>Movimientos recientes del periodo</h3><a href="/admin/abonos">Abrir Abonos</a></div>
          <p v-if="!data.recientes.length" class="analytics-empty">Sin movimientos en el periodo.</p>
          <div v-else class="analytics-table-scroll"><table><thead><tr><th>Fecha</th><th>Recaudo</th><th>Movimiento</th><th>Importe</th><th>Medio</th></tr></thead>
            <tbody><tr v-for="item in abonosPage" :key="item.id"><td>{{ item.fecha }}</td><td class="analytics-name">{{ item.recaudo }}</td><td>{{ humanLabel(item.tipo, 'movimiento') }}</td><td>{{ currency(item.monto) }}</td><td>{{ item.medio || '—' }}</td></tr></tbody>
          </table></div>
          <TablePagination v-if="data.recientes.length > ten" :offset="abonosOffset" :total="data.recientes.length"
            :page-size="ten" :visible-count="abonosPage.length" @page="abonosOffset = $event" />
        </section>
      </section>
    </template>
  </div>
</template>
