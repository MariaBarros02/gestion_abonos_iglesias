<script setup>
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import TablePagination from './TablePagination.vue'
import { humanLabel } from './analyticsLabels.js'
import { formatMoney } from './money.js'

const props = defineProps({ iglesia: {type:Object,default:null}, privacyUrl:String })
const API = '/api/v1/public/mis-aportes'
const page = ref('resumen')
const config = ref(null)
const fields = ref({ tipo_documento_id:'', documento:'', codigo_menor:'' })
const queryingMinor = ref(false)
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
  selection.value=null; detailTransactions.value={items:[],total:0}; fields.value={tipo_documento_id:'',documento:'',codigo_menor:''}
  queryingMinor.value=false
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
  if(queryingMinor.value && !/^[A-Z0-9]{6,32}$/.test(fields.value.codigo_menor.trim())) {
    message.value='Ingresa el código de consulta entregado por Pastoral (de 6 a 32 caracteres).'
    return
  }
  busy.value=true;message.value=''
  try {
    const response=await fetch(API+'/identificar',{
      method:'POST',headers:{'Content-Type':'application/json','X-Abonos-Request':'1'},
      credentials:'same-origin',cache:'no-store',
      body:JSON.stringify({...fields.value,tipo_documento_id:Number(fields.value.tipo_documento_id),
        codigo_menor:queryingMinor.value ? fields.value.codigo_menor.trim() : null,
        captcha:captcha.value}),
    })
    if(!response.ok){
      message.value=response.status===401 ?
        'No fue posible realizar la consulta con la información proporcionada. Verifica los datos o comunícate con la administración de la iglesia.' :
        'No se pudo validar la consulta. Verifica los datos y el CAPTCHA.'
      return
    }
    identified.value=true
    fields.value={tipo_documento_id:'',documento:'',codigo_menor:''}
    queryingMinor.value=false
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
  if(next==='movimientos') void list(0)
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
          <label class="member-minor-query-choice">
            <input v-model="queryingMinor" type="checkbox"
              @change="fields.codigo_menor=''">
            <span>La consulta es para un menor de edad</span>
          </label>
          <label v-if="queryingMinor">Código de consulta de menor
            <input v-model.trim="fields.codigo_menor" type="text" minlength="6" maxlength="32" required
              pattern="[A-Z0-9]{6,32}" autocapitalize="characters" autocomplete="off"
              placeholder="Código entregado por Pastoral"
              @input="fields.codigo_menor=fields.codigo_menor.toUpperCase()">
          </label>
          <div ref="captchaElement" class="member-captcha" aria-label="Verificación de seguridad"></div>
          <button type="submit" class="button button-primary member-submit" :disabled="busy||!captcha">
            {{ busy ? 'Consultando…' : 'Consultar información' }}
          </button>
        </form>
        <p v-if="queryingMinor" class="member-financial-muted">Para consultar los abonos de un menor, utiliza el código temporal generado por Pastoral.</p>
        <a :href="privacyUrl">Política de privacidad</a>
        <p v-if="iglesia?.correo" class="member-financial-muted">Contacto: {{ iglesia.correo }}</p>
      </div>
    </section>
    <template v-else>
      <header class="member-portal-heading">
        <div class="member-portal-identity">
          <img class="member-portal-logo" :src="institutionLogo" alt="" width="52" height="52">
          <div class="member-portal-identity-copy">
            <span class="member-portal-institution">{{ institutionName }}</span>
            <h1>{{ data?.nombre || 'Consulta financiera' }}</h1>
            <span class="member-eyebrow">Mi información financiera</span>
          </div>
        </div>
        <button type="button" class="button button-secondary member-logout" @click="logout">Finalizar consulta</button>
      </header>

      <div v-if="sessionWarning" class="member-expiry" role="status">
        Tu sesión finalizará por inactividad.
        <button class="button button-secondary" type="button" @click="extend">Continuar consulta</button>
      </div>

      <nav class="member-tabs" aria-label="Secciones de consulta">
        <button v-for="tab in [{id:'resumen',label:'Resumen'},{id:'movimientos',label:'Abonos y aportes'}]"
          :key="tab.id" type="button" :aria-current="page===tab.id?'page':undefined"
          :class="{active:page===tab.id}" @click="choose(tab.id)">{{ tab.label }}</button>
      </nav>

      <div v-if="loading && !data" class="member-skeleton-grid" aria-label="Cargando información" role="status">
        <div v-for="n in 4" :key="n" class="member-skeleton-card"></div>
      </div>

      <template v-if="data">
        <section v-if="page==='resumen'" aria-label="Resumen de mi situación financiera">
          <div class="member-kpis">
            <div><span>Dinero entregado por mí</span><strong>{{ amount(data.entregado) }}</strong></div>
            <div><span>Abonado a mis compromisos</span><strong>{{ amount(data.indicadores?.abonado) }}</strong></div>
            <div><span>Saldo pendiente</span><strong>{{ amount(data.indicadores?.pendiente) }}</strong></div>
            <div><span>Excedentes</span><strong>{{ amount(data.indicadores?.excedente) }}</strong></div>
          </div>

          <div class="member-resume-grid">
            <section v-if="coverage.pct!==null" class="member-panel member-chart-panel" aria-labelledby="member-cover-title">
              <div class="member-section-heading"><h2 id="member-cover-title">Cobertura de compromisos</h2></div>
              <div class="member-coverage-layout">
                <div class="member-donut" :style="{ '--coverage':coverage.pct+'%' }"
                  :aria-label="coverage.pct+' por ciento cubierto'" role="img">
                  <div><strong>{{ coverage.pct }} %</strong><span>Cubierto</span></div>
                </div>
                <dl class="member-chart-legend">
                  <div><dt>Abonado aplicado</dt><dd>{{ amount(coverage.covered) }}</dd></div>
                  <div><dt>Pendiente</dt><dd>{{ amount(coverage.pending) }}</dd></div>
                  <div><dt>Comprometido</dt><dd>{{ amount(coverage.total) }}</dd></div>
                </dl>
              </div>
            </section>

            <section v-if="hasActivity" class="member-panel member-chart-panel" aria-labelledby="member-evolution-title">
              <div class="member-section-heading"><h2 id="member-evolution-title">Evolución de mis aportes</h2></div>
              <div class="member-monthly" role="group" aria-label="Dinero entregado personalmente por mes">
                <div class="member-monthly-axis">
                  <span v-for="(tick,index) in moneyTicks" :key="index">{{ amount(tick.toFixed(0)) }}</span>
                </div>
                <div class="member-monthly-bars">
                  <div v-for="month in months" :key="month.mes" class="member-monthly-item">
                    <div class="member-monthly-column" :title="month.mes+' · '+amount(month.entregado)"
                      :aria-label="month.mes+': '+amount(month.entregado)" role="img">
                      <span :style="{height:Math.min(100,Math.max(0,Number(month.entregado))/monthlyCeiling*100)+'%'}"></span>
                    </div>
                    <small>{{ month.mes.slice(5) }}/{{ month.mes.slice(2,4) }}</small>
                  </div>
                </div>
              </div>
              <details class="member-chart-data"><summary>Ver valores por mes</summary>
                <ul><li v-for="month in months" :key="month.mes">{{ month.mes }}: {{ amount(month.entregado) }}</li></ul>
              </details>
            </section>
          </div>

          <section class="member-panel member-commitments-panel">
            <div class="member-section-heading"><h2>Mis compromisos</h2>
              <span class="member-count">{{ shown.length }} {{ shown.length===1?'compromiso':'compromisos' }}</span></div>
            <p v-if="!shown.length" class="member-financial-muted">No tienes compromisos financieros registrados.</p>
            <div v-else class="member-commitments">
              <article v-for="item in shown" :key="item.participante_id" class="member-commitment">
                <div class="member-commitment-top">
                  <div><h3>{{ item.nombre }}</h3>
                    <small>{{ item.categoria }} · {{ viewState(item) }}</small>
                    <small v-if="item.cupo">Cupo: {{ humanLabel(item.cupo,'cupo') }}</small>
                  </div>
                  <span v-if="item.precio_adquirido!==null" class="member-tag">Precio adquirido</span>
                </div>
                <div v-if="item.compromiso!==null" class="member-progress" role="img"
                  :aria-label="(percent(item.abonado,item.compromiso)??0)+' por ciento cubierto'">
                  <span :style="{width:(percent(item.abonado,item.compromiso)??0)+'%'}"></span>
                </div>
                <div class="member-amounts">
                  <span>Compromiso <b>{{ amount(item.compromiso) }}</b></span>
                  <span>Abonado <b>{{ amount(item.abonado) }}</b></span>
                  <span>Pendiente <b>{{ amount(item.pendiente) }}</b></span>
                </div>
                <button class="button button-secondary" type="button" @click="openDetail(item)">Ver detalle</button>
              </article>
            </div>
          </section>

          <section v-if="relatedOnly.length" class="member-panel member-related-panel">
            <div class="member-section-heading"><h2>Otros recaudos relacionados</h2></div>
            <ul class="member-related">
              <li v-for="f in relatedOnly" :key="f.id"><strong>{{ f.nombre }}</strong>
                <span>{{ f.dirigido?'Dirigido a mí':'Con aportes registrados' }}</span></li>
            </ul>
          </section>
        </section>

        <section v-else class="member-panel member-history-panel" aria-labelledby="member-history-heading">
          <div class="member-section-heading">
            <h2 id="member-history-heading">Historial de movimientos</h2>
            <span class="member-count">{{ movements.total }} {{ movements.total===1?'registro':'registros' }}</span>
          </div>
          <div class="member-history-filters">
            <label class="member-history-search">Buscar movimiento
              <span class="member-search-wrap"><svg aria-hidden="true" viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.8"><circle cx="10.7" cy="10.7" r="6.2"/><path d="m15.5 15.5 5 5"/></svg>
                <input v-model="search" type="search" placeholder="Evento, recaudo o concepto" maxlength="120" autocomplete="off">
              </span>
            </label>
            <label>Naturaleza del aporte
              <select v-model="nature"><option value="">Todas</option>
                <option value="propio">Abono propio</option>
                <option value="recibido">Aporte recibido</option>
                <option value="para_otros">Aporte para otra persona</option>
                <option value="voluntario">Aporte voluntario</option>
              </select>
            </label>
            <label>Tipo de movimiento
              <select v-model="type"><option value="">Todos</option>
                <option v-for="m in ['abono','anulacion','devolucion','traslado_salida','traslado_entrada']"
                  :key="m" :value="m">{{ humanLabel(m,'movimiento') }}</option>
              </select>
            </label>
            <label>Desde<input v-model="startDate" type="date"></label>
            <label>Hasta<input v-model="endDate" type="date"></label>
            <button type="button" class="button button-secondary member-filters-reset" @click="clearFilters">Limpiar</button>
          </div>
          <div v-if="loading" class="member-history-loading" role="status">
            <span class="member-skeleton-line"></span><span class="member-skeleton-line"></span>
            <span class="member-skeleton-line"></span>
            <span class="sr-only">Consultando movimientos…</span>
          </div>
          <p v-else-if="!rows.length" class="member-financial-muted member-empty-state">
            No se encontraron movimientos para los filtros seleccionados.
          </p>
          <template v-else>
            <div class="member-table-scroll member-desktop-history">
              <table class="member-movement-table">
                <thead><tr><th>Fecha</th><th>Evento o recaudo</th><th>Movimiento</th>
                  <th>Naturaleza</th><th>Método</th><th>Monto</th><th>Estado</th></tr></thead>
                <tbody><tr v-for="row in rows" :key="row.id">
                  <td>{{ dateFormat(row.fecha) }}</td>
                  <td class="member-name">{{ row.nombre }}</td>
                  <td><span class="member-movement-chip" :class="'member-movement-chip--'+movementTone(row)">
                    {{ movementText(row) }}</span></td>
                  <td><span class="member-nature">{{ natureText(row) }}</span></td>
                  <td>{{ row.metodo || '—' }}</td>
                  <td class="member-money">{{ amount(row.monto) }}</td>
                  <td>{{ row.estado }}</td>
                </tr></tbody>
              </table>
            </div>
            <div class="member-mobile-history" aria-label="Movimientos personales">
              <article v-for="row in rows" :key="'compact-'+row.id" class="member-mobile-movement">
                <div class="member-mobile-movement-top">
                  <strong>{{ row.nombre }}</strong>
                  <b class="member-money">{{ amount(row.monto) }}</b>
                </div>
                <div class="member-mobile-movement-meta">
                  <span>{{ dateFormat(row.fecha) }}</span>
                  <span class="member-movement-chip" :class="'member-movement-chip--'+movementTone(row)">{{ movementText(row) }}</span>
                  <span class="member-nature">{{ natureText(row) }}</span>
                </div>
                <small v-if="row.metodo">{{ row.metodo }}</small>
                <small v-if="row.estado && row.tipo!=='abono'">{{ row.estado }}</small>
              </article>
            </div>
          </template>
          <TablePagination :offset="offset" :total="movements.total" :page-size="10"
            :visible-count="rows.length" :busy="loading" hide-single-page-controls
            pagination-label="Páginas del historial financiero" @page="list"/>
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
