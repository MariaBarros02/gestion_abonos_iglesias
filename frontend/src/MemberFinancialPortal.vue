<script setup>
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import TablePagination from './TablePagination.vue'
import { humanLabel } from './analyticsLabels.js'
import { formatMoney } from './money.js'

const props = defineProps({ iglesia: {type:Object,default:null}, privacyUrl:String })
const API = '/api/v1/public/mis-aportes'
const page = ref('resumen')
const config = ref(null)
const fields = ref({ tipo_documento_id:'', documento:'' })
const captcha = ref('')
const captchaElement = ref(null)
const busy = ref(false)
const loading = ref(false)
const message = ref('')
const data = ref(null)
const identified = ref(false)
const movements = ref({ items:[],total:0 })
const selection = ref(null)
const detailTransactions = ref({items:[],total:0})
const detailLoading = ref(false)
const detailOffset = ref(0)
const nature = ref('')
const offset = ref(0)
const search = ref('')
const type = ref('')
const startDate = ref('')
const endDate = ref('')
const remaining = ref(600)
const now = ref(Date.now())
let ticker,widget,script,timer,requestSequence=0,disposed=false
const expiryAt = ref(0)
const currencyCode = computed(() => data.value?.moneda || props.iglesia?.moneda || 'COP')
const amount = value => value === null || value === undefined ? '—' :
  (currencyCode.value === 'COP' ? '$ ' : currencyCode.value + ' ') +
  (formatMoney(String(value)) || '0,00')
const toMinor = value => {
  const raw=String(value??'0')
  const matched=/^(-?)(\d+)(?:\.(\d{1,2}))?$/.exec(raw)
  if(!matched) return 0n
  const units=BigInt(matched[2])*100n+BigInt((matched[3]||'').padEnd(2,'0')||'0')
  return matched[1] ? -units : units
}
const decimalFromMinor = value => {
  const negative=value<0n
  const positive=negative?-value:value
  return (negative?'-':'')+(positive/100n).toString()+'.'+(positive%100n).toString().padStart(2,'0')
}
const percent = (covered,total) => {
  const n=toMinor(total),b=toMinor(covered)
  return n>0n ? Number((b*100n/n)<0n?0n:(b*100n/n)>100n?100n:b*100n/n) : null
}
const coverage = computed(() => {
  const commitments=(data.value?.compromisos || []).filter(x=>x.estado_participacion==='activo' && x.compromiso!==null)
  const total=commitments.reduce((sum,x)=>sum+toMinor(x.compromiso),0n)
  const pending=commitments.reduce((sum,x)=>sum+toMinor(x.pendiente),0n)
  const covered=total>pending ? total-pending : 0n
  return { total:decimalFromMinor(total),pending:decimalFromMinor(pending),
    covered:decimalFromMinor(covered),pct:total>0n?Number(covered*100n/total):null }
})
const months = computed(() => data.value?.evolucion_aportes || [])
const monthlyCeiling = computed(() => Math.max(1,...months.value.map(x=>Math.max(0,Number(x.entregado)))))
const moneyTicks = computed(() => [1,.5,0].map(step=>monthlyCeiling.value*step))
const rows = computed(() => movements.value.items || [])
const shown = computed(() => data.value?.compromisos || [])
const relatedOnly = computed(() => (data.value?.recaudos_relacionados || []).filter(item => !item.compromiso))
const institutionName = computed(() => props.iglesia?.nombre || 'Mi iglesia')
const institutionLogo = computed(() => props.iglesia?.logo_url || '/icon-192.png')
const natureLabels = {
  propio: 'Abono propio',
  recibido: 'Aporte recibido',
  para_otros: 'Aporte para otra persona',
  voluntario: 'Aporte voluntario',
}
const natureText = row => natureLabels[row.naturaleza] || 'Movimiento relacionado'
const movementText = row => row.tipo_visible || humanLabel(row.tipo,'movimiento')
const movementTone = row => row.tipo === 'devolucion' || row.tipo === 'anulacion' ? 'negative'
  : row.tipo?.startsWith('traslado_') ? 'transfer'
  : row.reemplaza_id || row.tipo_visible === 'Abono corregido' ? 'adjusted' : 'positive'
const hasActivity = computed(() => months.value.length > 1 && months.value.some(m => toMinor(m.entregado) !== 0n))
const sessionWarning = computed(() => identified.value && (expiryAt.value - now.value) <= 60000)
const dateFormat = value => value ? String(value).slice(0,10).split('-').reverse().join('/') : '—'
const viewState = row => {
  if(row.estado_participacion==='cancelado') return 'Cancelado'
  if(row.compromiso===null) return 'Sin compromiso definido'
  if(Number(row.excedente)>0) return 'Con excedente'
  if(Number(row.pendiente)===0) return 'Pagado'
  if(Number(row.abonado)>0) return 'Pago parcial'
  return 'Pendiente de pago'
}
const request = async (path,options={}) => {
  const response=await fetch(API+path,{credentials:'same-origin',cache:'no-store',...options})
  if(response.status===401||response.status===403) {
    clearSession('Tu sesión ha finalizado. Realiza una nueva consulta para continuar.')
    throw new Error('consulta_expirada')
  }
  if(!response.ok) throw new Error(response.status===404 ?
    'La consulta personal no está disponible.' : 'No se pudo completar la consulta. Inténtalo de nuevo.')
  return response.status===204 ? null : response.json()
}
function clearSession(reason='') {
  ++requestSequence
  identified.value=false; data.value=null; movements.value={items:[],total:0}
  selection.value=null; detailTransactions.value={items:[],total:0}; fields.value={tipo_documento_id:'',documento:''}
  page.value='resumen'; captcha.value=''; message.value=reason
  expiryAt.value=0
  void nextTick(initCaptcha)
}
function resetCaptcha() {
  captcha.value=''
  try { if(widget!==undefined && window.turnstile) window.turnstile.reset(widget) } catch {}
}
async function initCaptcha() {
  if(disposed || !config.value?.habilitado || !captchaElement.value) return
  if(window.turnstile) {
    if(widget!==undefined){try{window.turnstile.remove(widget)}catch{}}
    widget=window.turnstile.render(captchaElement.value,{
      sitekey:config.value.sitio,action:'consulta_abonos',language:'es',
      callback: token=>captcha.value=token,
      'expired-callback':()=>captcha.value='',
      'error-callback':()=>{captcha.value='';message.value='No se pudo verificar el CAPTCHA.'},
    })
    return
  }
  if(script) return
  script=document.createElement('script')
  script.src='https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit'
  script.onload=()=>{script=null;void initCaptcha()}
  script.onerror=()=>{script=null;message.value='No se pudo cargar la verificación de seguridad.'}
  document.head.append(script)
}
async function initial() {
  busy.value=true
  try {
    const res=await fetch(API+'/configuracion',{cache:'no-store'})
    if(!res.ok) throw new Error('No fue posible cargar la consulta.')
    config.value=await res.json()
    if(!config.value.habilitado) return
    const previous=await fetch(API+'/sesion',{credentials:'same-origin',cache:'no-store'})
    if(previous.ok) {
      identified.value=true
      const state=await previous.json()
      expiryAt.value=new Date(state.vence_en).getTime()
      await loadSummary()
    } else await nextTick(initCaptcha)
  } catch(e) {message.value=e.message}
  finally {busy.value=false}
}
async function identify() {
  if(busy.value || !captcha.value) return
  busy.value=true;message.value=''
  try {
    const response=await fetch(API+'/identificar',{
      method:'POST',headers:{'Content-Type':'application/json','X-Abonos-Request':'1'},
      credentials:'same-origin',cache:'no-store',
      body:JSON.stringify({...fields.value,tipo_documento_id:Number(fields.value.tipo_documento_id),captcha:captcha.value}),
    })
    if(!response.ok){
      message.value=response.status===401 ?
        'No fue posible realizar la consulta con la información proporcionada. Verifica los datos o comunícate con la administración de la iglesia.' :
        'No se pudo validar la consulta. Verifica los datos y el CAPTCHA.'
      return
    }
    identified.value=true
    fields.value={tipo_documento_id:'',documento:''}
    expiryAt.value=Date.now()+600000
    page.value='resumen'
    await loadSummary()
  }catch {message.value='No fue posible conectar con el servicio. Inténtalo de nuevo.'}
  finally{busy.value=false;resetCaptcha()}
}
async function loadSummary() {
  loading.value=true
  try {
    const payload=await request('/resumen')
    data.value=payload
    expiryAt.value=Date.now()+600000
  }catch(e){if(e.message!=='consulta_expirada')message.value=e.message}
  finally {loading.value=false}
}
async function list(offsetValue=0) {
  if(!identified.value) return
  const order=++requestSequence
  loading.value=true;message.value=''
  const query=new URLSearchParams({limite:'10',offset:String(offsetValue),
    q:search.value.trim(),tipo:type.value,naturaleza:nature.value})
  if(startDate.value)query.set('desde',startDate.value)
  if(endDate.value)query.set('hasta',endDate.value)
  try {
    const result=await request('/historial?'+query)
    if(order===requestSequence){
      const lastOffset=Math.max(0,(Math.ceil(result.total/10)-1)*10)
      if(offsetValue>lastOffset) {
        await list(lastOffset)
        return
      }
      movements.value=result
      offset.value=offsetValue
      expiryAt.value=Date.now()+600000
    }
  }catch(e){if(e.message!=='consulta_expirada' && order===requestSequence)message.value=e.message}
  finally{if(order===requestSequence)loading.value=false}
}
async function openDetail(item) {
  selection.value=item
  detailTransactions.value={items:[],total:0}
  detailOffset.value=0
  await loadDetail(0)
}
async function loadDetail(nextOffset=0) {
  if(!selection.value) return
  detailLoading.value=true
  try {
    const result=await request('/compromisos/'+selection.value.participante_id+
      '/movimientos?limite=10&offset='+nextOffset)
    const lastOffset=Math.max(0,(Math.ceil(result.total/10)-1)*10)
    if(nextOffset>lastOffset){
      await loadDetail(lastOffset)
      return
    }
    detailTransactions.value=result
    detailOffset.value=nextOffset
    expiryAt.value=Date.now()+600000
  } catch(e) { if(e.message!=='consulta_expirada') message.value=e.message }
  finally {detailLoading.value=false}
}
function clearFilters() {
  search.value='';type.value='';nature.value='';startDate.value='';endDate.value=''
}
function choose(next) {
  if(page.value===next) return
  page.value=next
  selection.value=null
  ++requestSequence
  clearTimeout(timer)
  offset.value=0
  if(next==='movimientos') {
    clearFilters()
    void list(0)
  }
}
watch([search,type,nature,startDate,endDate],()=>{
  if(!identified.value || page.value!=='movimientos') return
  ++requestSequence
  offset.value=0
  movements.value={items:[],total:0}
  if(startDate.value && endDate.value && startDate.value>endDate.value) {
    message.value='El inicio del periodo no puede ser posterior al final.'
    return
  }
  clearTimeout(timer)
  timer=setTimeout(()=>list(0),300)
})
async function logout() {
  try {
    const result=await fetch(API+'/salir',{method:'POST',headers:{'X-Abonos-Request':'1'},
      credentials:'same-origin',cache:'no-store'})
    if(!result.ok) throw new Error()
    clearSession('')
  } catch { message.value='No fue posible finalizar la sesión. Inténtalo de nuevo.' }
}
async function extend() {
  if(!identified.value) return
  if(page.value==='resumen') await loadSummary()
  else await list(offset.value)
}
onMounted(()=>{
  ticker=setInterval(()=>{
    now.value=Date.now()
    remaining.value=Math.max(0,Math.ceil((expiryAt.value-now.value)/1000))
    if(identified.value && remaining.value===0) clearSession('Tu sesión ha finalizado por inactividad.')
  },1000)
  void initial()
})
onUnmounted(()=>{
  disposed=true;clearInterval(ticker);clearTimeout(timer)
  if(widget!==undefined)try{window.turnstile?.remove(widget)}catch{}
  script?.remove()
})
</script>

<template>
  <main id="contenido" class="member-financial page-width" tabindex="-1">
    <div v-if="message" class="member-financial-alert" role="alert">{{ message }}
      <button type="button" @click="message='' " aria-label="Cerrar aviso">×</button>
    </div>
    <section v-if="!identified" class="member-login" aria-labelledby="member-login-title">
      <div class="member-login-card">
        <span class="member-eyebrow">Portal de integrantes</span>
        <h1 id="member-login-title">Consulta tus aportes</h1>
        <p>Revisa tus compromisos, abonos y aportes en un solo lugar.</p>
        <div v-if="!config" class="member-financial-muted" role="status">Cargando configuración…</div>
        <div v-else-if="!config.habilitado" class="member-financial-muted" role="status">
          Esta consulta todavía no está habilitada. Comunícate con la administración de la iglesia.
        </div>
        <form v-else class="member-login-form" @submit.prevent="identify">
          <label>Tipo de documento
            <select v-model="fields.tipo_documento_id" required>
              <option value="">Seleccionar tipo</option>
              <option v-for="t in config.tipos_documento" :key="t.id" :value="t.id">{{ t.nombre }}</option>
            </select>
          </label>
          <label>Número de documento
            <input v-model="fields.documento" type="text" required maxlength="80" autocomplete="off"
              placeholder="Escribe el número de documento">
          </label>
          <div ref="captchaElement" class="member-captcha" aria-label="Verificación de seguridad"></div>
          <button type="submit" class="button button-primary member-submit" :disabled="busy||!captcha">
            {{ busy ? 'Consultando…' : 'Consultar información' }}
          </button>
        </form>
        <p class="member-financial-muted">Las consultas de menores deben realizarse mediante la administración y su representante autorizado.</p>
        <a :href="privacyUrl">Política de privacidad</a>
        <p v-if="iglesia?.correo" class="member-financial-muted">Contacto: {{ iglesia.correo }}</p>
      </div>
    </section>
    <template v-else>
      <div class="member-titlebar">
        <div><span class="member-eyebrow">Portal de integrantes</span>
          <h1>Consulta financiera personal</h1></div>
        <button class="button button-secondary" type="button" @click="logout">Salir</button>
      </div>
      <div v-if="sessionWarning" class="member-expiry" role="status">
        Tu sesión está a punto de finalizar por inactividad.
        <button class="button button-secondary" type="button" @click="extend">Continuar consulta</button>
      </div>
      <div class="member-welcome"><h2>Hola, {{ data?.nombre || 'integrante' }}</h2>
        <p>Consulta únicamente los movimientos y compromisos relacionados contigo.</p></div>
      <nav class="member-tabs" aria-label="Secciones de consulta">
        <button v-for="tab in [{id:'resumen',label:'Resumen'},{id:'abonos',label:'Mis abonos'},
          {id:'aportes',label:'Mis aportes'}]" :key="tab.id" type="button"
          :aria-current="page===tab.id?'page':undefined" :class="{active:page===tab.id}"
          @click="choose(tab.id)">{{ tab.label }}</button>
      </nav>
      <div v-if="loading && !data" role="status" class="member-financial-muted">Consultando información…</div>
      <template v-if="data">
        <div class="member-kpis">
          <div><span>Total abonado a mis compromisos</span><strong>{{ amount(data.indicadores?.abonado) }}</strong></div>
          <div><span>Saldo pendiente actual</span><strong>{{ amount(data.indicadores?.pendiente) }}</strong></div>
          <div><span>Mis aportes entregados</span><strong>{{ amount(data.entregado) }}</strong></div>
          <div><span>Excedentes</span><strong>{{ amount(data.indicadores?.excedente) }}</strong></div>
        </div>
        <section v-if="page==='resumen'">
          <div class="member-resume-grid">
            <section class="member-panel">
              <h2>Cobertura de compromisos</h2>
              <template v-if="coverage.pct!==null">
                <div class="member-donut" :style="{ '--coverage':coverage.pct+'%' }"
                  :aria-label="coverage.pct+' por ciento cubierto'" role="img">
                  <div><strong>{{ coverage.pct }} %</strong><span>Cubierto</span></div></div>
                <p>Comprometido: <strong>{{ amount(coverage.total) }}</strong></p>
                <p>Abonado aplicado: <strong>{{ amount(coverage.covered) }}</strong></p>
                <p>Pendiente: <strong>{{ amount(coverage.pending) }}</strong></p>
              </template>
              <p v-else class="member-financial-muted">No existen compromisos con precio definido.</p>
            </section>
            <section class="member-panel">
              <h2>Evolución de mis aportes</h2>
              <p class="member-financial-muted">Aportes realizados personalmente, según fecha de recepción.</p>
              <p v-if="months.length < 2" class="member-financial-muted">Todavía no hay suficientes periodos para mostrar una evolución.</p>
              <div v-else class="member-monthly" role="group" aria-label="Evolución mensual de aportes propios">
                <div class="member-monthly-axis">
                  <span v-for="(tick,index) in moneyTicks" :key="index">{{ amount(tick.toFixed(0)) }}</span>
                </div>
                <div class="member-monthly-bars">
                  <div v-for="month in months" :key="month.mes" class="member-monthly-item">
                    <div class="member-monthly-column" :title="month.mes+' · '+amount(month.entregado)">
                      <span :style="{height:Math.min(100,Math.abs(Number(month.entregado))/monthlyCeiling*100)+'%'}"></span>
                    </div>
                    <small>{{ month.mes.slice(5) }}/{{ month.mes.slice(2,4) }}</small>
                  </div>
                </div>
              </div>
            </section>
                        <section class="member-panel">
              <h2>Recaudos relacionados</h2>
              <p v-if="!funds.length" class="member-financial-muted">No hay recaudos relacionados con tu consulta.</p>
              <ul v-else class="member-related">
                <li v-for="f in funds" :key="f.id">
                  <strong>{{ f.nombre }}</strong>
                  <span>{{ f.compromiso?'Con compromiso':f.dirigido?'Dirigido a mí':'Con historial propio' }}</span>
                </li>
              </ul>
            </section>
          </div>
          <section class="member-panel">
            <h2>Mis compromisos</h2>
            <p v-if="!shown.length" class="member-financial-muted">Actualmente no tienes compromisos financieros registrados.</p>
            <div v-else class="member-commitments">
              <article v-for="item in shown" :key="item.participante_id" class="member-commitment">
                <div class="member-commitment-top"><div><h3>{{ item.nombre }}</h3>
                  <small>{{ item.categoria }} · {{ viewState(item) }}</small></div>
                  <span v-if="item.precio_adquirido" class="member-tag">Precio adquirido</span>
                </div>
                <div v-if="item.compromiso!==null" class="member-progress" role="img"
                  :aria-label="(percent(item.abonado,item.compromiso)??0)+' % cubierto'">
                  <span :style="{width:(percent(item.abonado,item.compromiso)??0)+'%'}"></span></div>
                <div class="member-amounts"><span>Abonado <b>{{ amount(item.abonado) }}</b></span>
                  <span>Compromiso <b>{{ amount(item.compromiso) }}</b></span>
                  <span>Pendiente <b>{{ amount(item.pendiente) }}</b></span></div>
                <button class="button button-secondary" type="button" @click="openDetail(item)">Ver detalle</button>
              </article>
            </div>
          </section>
        </section>
        <section v-else class="member-panel">
          <h2>{{ page==='abonos'?'Mis abonos':'Mis aportes' }}</h2>
          <div v-if="page==='aportes'" class="member-aporte-summary" aria-label="Desglose de mis aportes entregados">
            <div><span>A mis compromisos</span><strong>{{ amount(data.desglose_aportes?.propios) }}</strong></div>
            <div><span>Para otras personas</span><strong>{{ amount(data.desglose_aportes?.terceros) }}</strong></div>
            <div><span>Donaciones generales</span><strong>{{ amount(data.desglose_aportes?.voluntarios) }}</strong></div>
          </div>
          <div v-if="page==='aportes'" class="member-subtabs">
            <button type="button" :class="{active:subsection==='entregados'}" @click="subsection='entregados'">Dinero entregado por mí</button>
            <button type="button" :class="{active:subsection==='recibidos'}" @click="subsection='recibidos'">Aportes recibidos de terceros</button>
          </div>
          <div class="member-filters">
            <label>Buscar recaudo o evento<input v-model="search" type="search" placeholder="Buscar por nombre…"></label>
            <label>Tipo de movimiento<select v-model="type">
              <option value="">Todos</option><option v-for="m in ['abono','anulacion','devolucion','traslado_salida','traslado_entrada']" :key="m" :value="m">{{ humanLabel(m,'movimiento') }}</option>
            </select></label>
            <label>Recaudo<select v-model="fund"><option value="">Todos</option>
              <option v-for="f in funds" :key="f.id" :value="f.id">{{ f.nombre }}</option>
            </select></label>
            <label>Desde<input v-model="startDate" type="date"></label>
            <label>Hasta<input v-model="endDate" type="date"></label>
            <button class="button button-secondary" type="button" @click="clearFilters">Limpiar filtros</button>
          </div>
          <p v-if="loading" role="status" class="member-financial-muted">Consultando movimientos…</p>
          <p v-else-if="!rows.length" class="member-financial-muted">No se encontraron movimientos para los filtros seleccionados.</p>
          <div v-else class="member-table-scroll"><table class="member-movement-table">
            <thead><tr><th>Fecha</th><th>Evento o recaudo</th><th>Movimiento</th>
              <th>Importe</th><th>Método</th><th>Estado</th><th v-if="page==='aportes'">Destino</th></tr></thead>
            <tbody><tr v-for="row in rows" :key="row.id">
              <td>{{ dateFormat(row.fecha) }}</td><td class="member-name">{{ row.nombre }}</td>
              <td>{{ humanLabel(row.tipo,'movimiento') }}</td><td class="member-money">{{ amount(row.monto) }}</td>
              <td>{{ row.metodo || '—' }}</td><td>{{ row.estado }}</td>
              <td v-if="page==='aportes'">{{ subsection==='recibidos'?row.origen:row.destino }}</td>
            </tr></tbody>
          </table></div>
          <TablePagination :offset="offset" :total="movements.total" :page-size="10"
            :visible-count="rows.length" :busy="loading" hide-single-page-controls
            @page="list"/>
        </section>
      </template>
      <div v-if="selection" class="member-modal-backdrop" @click.self="selection=null">
        <section role="dialog" aria-modal="true" aria-labelledby="member-detail-title" class="member-detail">
          <div class="member-commitment-top">
            <h2 id="member-detail-title">{{ selection.nombre }}</h2>
            <button type="button" class="button button-secondary" @click="selection=null">Cerrar</button>
          </div>
          <p>{{ selection.descripcion || 'Consulta de compromiso personal' }}</p>
          <dl class="member-detail-list">
            <div><dt>Estado</dt><dd>{{ viewState(selection) }}</dd></div>
            <div><dt>Modalidad</dt><dd>{{ humanLabel(selection.modalidad,'modalidad') }}</dd></div>
            <div><dt>Compromiso</dt><dd>{{ amount(selection.compromiso) }}</dd></div>
            <div><dt>Abonado</dt><dd>{{ amount(selection.abonado) }}</dd></div>
            <div><dt>Saldo pendiente</dt><dd>{{ amount(selection.pendiente) }}</dd></div>
            <div><dt>Excedente</dt><dd>{{ amount(selection.excedente) }}</dd></div>
            <div v-if="selection.precio_adquirido"><dt>Precio adquirido</dt><dd>{{ amount(selection.precio_adquirido) }}</dd></div>
            <div v-if="selection.etapa"><dt>Etapa actual</dt><dd>{{ selection.etapa }}</dd></div>
            <div v-if="selection.etapa_fin"><dt>Final de etapa</dt><dd>{{ dateFormat(selection.etapa_fin) }}</dd></div>
            <div v-if="selection.inscripcion_estado"><dt>Inscripción</dt><dd>{{ humanLabel(selection.inscripcion_estado,'estado') }}</dd></div>
            <div v-if="selection.cupo"><dt>Cupo</dt><dd>{{ humanLabel(selection.cupo,'cupo') }}</dd></div>
            <div v-if="selection.reserva_vence"><dt>Vencimiento de reserva</dt><dd>{{ dateFormat(selection.reserva_vence) }}</dd></div>
            <div v-if="selection.evento_inicio"><dt>Inicio del evento</dt><dd>{{ dateFormat(selection.evento_inicio) }}</dd></div>
          </dl>
          <section class="member-detail-history">
            <h3>Movimientos asociados</h3>
            <p v-if="detailLoading" class="member-financial-muted" role="status">Consultando historial…</p>
            <p v-else-if="!detailTransactions.items.length" class="member-financial-muted">No hay movimientos para este compromiso.</p>
            <div v-else class="member-table-scroll">
              <table class="member-movement-table"><thead><tr><th>Fecha</th><th>Movimiento</th><th>Monto</th></tr></thead>
              <tbody><tr v-for="m in detailTransactions.items" :key="m.id">
                <td>{{ dateFormat(m.fecha) }}</td><td>{{ humanLabel(m.tipo,'movimiento') }}</td>
                <td class="member-money">{{ amount(m.monto) }}</td>
              </tr></tbody></table>
            </div>
            <TablePagination :offset="detailOffset" :total="detailTransactions.total"
              :page-size="10" :visible-count="detailTransactions.items.length"
              :busy="detailLoading" hide-single-page-controls @page="loadDetail" />
          </section>
        </section>
      </div>
    </template>
  </main>
</template>
