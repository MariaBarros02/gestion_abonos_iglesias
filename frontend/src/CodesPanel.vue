<script setup>
import { computed, nextTick, onMounted, reactive, ref } from 'vue'

import { t } from './i18n.js'
import ActionNotice from './ActionNotice.vue'
import { DEFAULT_CODE_LENGTH, MAX_CODE_LENGTH, MIN_CODE_LENGTH, normalizeCode, randomCode } from './code-utils.js'


const emit = defineEmits(['session-ended'])
const endpoint = '/api/v1/admin/codigos'
const busy = ref(false)
const notice = ref('')
const events = ref([])
const minorCodes = ref([])
const minorOffset = ref(0)
const minorTypes = ref([])
const minorDraft = reactive({ tipo_documento_id:'', documento:'' })
const purpose = ref('registro')
const destination = ref('registro')
function changeDestination() {
  if (destination.value === 'menor') {
    purpose.value = 'menor'
    draft.evento_id = ''
  } else if (destination.value === 'registro') {
    purpose.value = 'registro'
    draft.evento_id = ''
  } else {
    purpose.value = 'evento'
    draft.evento_id = Number(destination.value.slice(7))
  }
}
const items = ref([])
const offset = ref(0)
const draft = reactive({ evento_id: '', inicio: '', fin: '', limite: '', codigo: '', longitud: DEFAULT_CODE_LENGTH })
const generated = ref(null)
const canvas = ref(null)
const revoke = ref(null)
const revokeMinor = ref(false)
const reason = ref('')
const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
const props = defineProps({ dateTime: { type: Intl.DateTimeFormat, required: true } })
const compactDate = computed(() => {
  const opts = props.dateTime.resolvedOptions()
  return new Intl.DateTimeFormat(opts.locale, { timeZone: opts.timeZone,
    day: '2-digit', month: '2-digit', year: 'numeric', hour: 'numeric', minute: '2-digit' })
})
function shortDate(value) {
  return value ? compactDate.value.format(new Date(value)).replace(/,\s*/, ' · ') : '—'
}
function codeState(item) {
  if (item.revocado) return 'revocado'
  if (new Date(item.fin).getTime() <= Date.now()) return 'vencido'
  if (new Date(item.inicio).getTime() > Date.now()) return 'programado'
  if ((item.minor ? 1 : item.limite) && item.usos >= (item.minor ? 1 : item.limite)) return 'agotado'
  return 'activo'
}
const activeCount = computed(() => [...items.value,...minorCodes.value].filter(item => codeState(item) === 'activo').length)
const revokedCount = computed(() => [...items.value,...minorCodes.value].filter(item => item.revocado).length)
const stateLabels = computed(() => ({
  revocado: t('uiCodeStateRevoked'), vencido: t('uiCodeStateExpired'),
  programado: t('uiCodeStateScheduled'), agotado: t('uiCodeStateExhausted'),
  activo: t('uiCodeStateActive'),
}))

async function request(url, method = 'GET', data) {
  const response = await fetch(url, method === 'GET' ? undefined : {
    method, headers: { 'Content-Type': 'application/json', 'X-Abonos-Request': '1' }, body: JSON.stringify(data),
  })
  if (response.status === 401 || response.status === 403) emit('session-ended')
  if (response.status === 204) return null
  if (response.status === 409) throw new Error('codeAlreadyExists')
  if (response.status === 422) {
    const detail = await response.json().catch(()=>null)
    throw new Error(detail?.detail === 'menor_sin_autorizacion_vigente'
      ? 'menor_sin_autorizacion_vigente' : 'invalidTechnicalDates')
  }
  if (!response.ok) throw new Error('sessionFailed')
  return response.json()
}

async function loadMinorCodes(reset=true) {
  const page = await request(endpoint + '/menores?offset=' + (reset ? 0 : minorOffset.value))
  const items = page.items.map(item => ({
    ...item,minor:true,limite:1,evento:'Consulta de abonos de menor',
  }))
  minorCodes.value = reset ? items : [...minorCodes.value,...items]
  minorOffset.value = page.siguiente_offset
}
async function load(reset = false) {
  const page = await request(`${endpoint}?offset=${reset ? 0 : offset.value}`)
  items.value = reset ? page.items : [...items.value, ...page.items]
  offset.value = page.siguiente_offset
}

async function run(operation) {
  busy.value = true
  notice.value = ''
  try {
    await operation()
  } catch (error) {
    notice.value = ['invalidTechnicalDates', 'codeAlreadyExists',
      'menor_sin_autorizacion_vigente'].includes(error.message) ? error.message : 'sessionFailed'
  } finally {
    busy.value = false
  }
}

async function showDetails(item) {
  generated.value = item
  await nextTick()
  if (canvas.value && (item.enlace || item.codigo)) {
    const { default: qr } = await import('qrcode')
    if (canvas.value) await qr.toCanvas(canvas.value, item.enlace || item.codigo, { width: 208, margin: 2 })
  }
}

async function copyValue(value) {
  try {
    await navigator.clipboard.writeText(value)
    notice.value = 'copied'
  } catch {
    notice.value = 'copyFailed'
  }
}

function fillRandomCode() {
  try {
    draft.codigo = randomCode(Number(draft.longitud))
  } catch {
    notice.value = 'invalidCodeLength'
  }
}

function create() {
  return run(async () => {
    const { inicio, fin, limite, evento_id, codigo, longitud } = draft
    if (purpose.value === 'menor') {
      const created = await request(endpoint + '/menores', 'POST', {
        tipo_documento_id: Number(minorDraft.tipo_documento_id),
        documento: minorDraft.documento.trim(),
        inicio: new Date(inicio).toISOString(),
        fin: new Date(fin).toISOString(),
      })
      Object.assign(minorDraft, {tipo_documento_id:'', documento:''})
      Object.assign(draft, { evento_id:'', inicio:'', fin:'', limite:'', codigo:'', longitud:DEFAULT_CODE_LENGTH })
      purpose.value = 'registro'
      destination.value = 'registro'
      await loadMinorCodes()
      await showDetails({ id:created.id, codigo:created.codigo,
        evento:'Consulta de abonos de menor', minor:true })
      notice.value = 'saved'
      return
    }
    const created = await request(endpoint, 'POST', {
      inicio: new Date(inicio).toISOString(), fin: new Date(fin).toISOString(), limite: limite || null,
      evento_id: evento_id || null, codigo: codigo || randomCode(Number(longitud)),
    })
    Object.assign(draft, { evento_id: '', inicio: '', fin: '', limite: '', codigo: '', longitud: DEFAULT_CODE_LENGTH })
    purpose.value = 'registro'
    destination.value = 'registro'
    await load(true)
    await showDetails(items.value.find(item => item.id === created.id) || created)
    notice.value = 'saved'
  })
}

function revokeCode() {
  return run(async () => {
    const revokedId = revoke.value
    const isMinor = revokeMinor.value
    await request(isMinor ? `${endpoint}/menores/${revokedId}/revocacion` :
      `${endpoint}/${revokedId}/revocacion`, 'PATCH', { motivo: reason.value })
    const selectedId = generated.value?.id
    revoke.value = null
    revokeMinor.value = false
    reason.value = ''
    await Promise.all([load(true),loadMinorCodes()])
    if (selectedId === revokedId && Boolean(generated.value?.minor) === isMinor)
      await showDetails(isMinor
        ? { ...generated.value, revocado:new Date().toISOString() }
        : items.value.find(item => item.id === selectedId) || generated.value)
    notice.value = 'saved'
  })
}

onMounted(() => run(async () => {
  const [choices, types] = await Promise.all([
    request(endpoint + '/eventos'),
    request(endpoint + '/menores/tipos-documento'),
    load(true),loadMinorCodes(),
  ])
  events.value = choices
  minorTypes.value = types
}))
</script>

<template>
  <div class="codes-workspace" :aria-busy="busy">
    <header class="codes-hero">
      <div class="codes-hero-content">
        <span class="codes-overline">{{ t('uiCodesEyebrow') }}</span>
        <h3>{{ t('uiCodesTitle') }}</h3>
        <p>{{ t('uiCodesLead') }}</p>
      </div>
      <div class="codes-hero-mark" aria-hidden="true">#</div>
    </header>

    <ActionNotice v-if="notice" :code="notice">{{ notice==='menor_sin_autorizacion_vigente'
      ? 'No se puede crear el código: el menor debe tener autorización y representación verificadas por Pastoral, con consentimiento vigente.'
      : t(notice) }}</ActionNotice>

    <div class="codes-stats" aria-label="Resumen de códigos cargados">
      <div class="codes-stat"><span>{{ t('uiCodesShown') }}</span><strong>{{ items.length + minorCodes.length }}</strong><small>{{ t('uiCodesCurrentList') }}</small></div>
      <div class="codes-stat codes-stat--active"><span>{{ t('uiCodesActive') }}</span><strong>{{ activeCount }}</strong><small>{{ t('uiCodesActiveLead') }}</small></div>
      <div class="codes-stat codes-stat--revoked"><span>{{ t('uiCodesRevoked') }}</span><strong>{{ revokedCount }}</strong><small>{{ t('uiCodesRevokedLead') }}</small></div>
    </div>

    <section class="codes-section codes-create" aria-labelledby="codes-new-heading">
      <div class="codes-section-heading">
        <div class="codes-section-icon" aria-hidden="true">＋</div>
        <div><span class="codes-overline">{{ t('uiCodesNewEyebrow') }}</span><h4 id="codes-new-heading">{{ t('uiCodesCreateTitle') }}</h4>
          <p>{{ t('uiCodesCreateLead') }}</p></div>
      </div>
      <form class="codes-create-form" @submit.prevent="create">
        <div class="codes-fieldset">
          <div class="codes-subheading"><span>01</span><strong>{{ t('uiCodesPurpose') }}</strong></div>
          <div class="codes-fields-grid">
            <label>{{ t('codePurpose') }}
              <select v-model="destination" class="language-select" @change="changeDestination">
                <option value="registro">{{ t('selfRegistration') }}</option>
                <option value="menor">Autorización para consultar abonos de menores de edad</option>
                <optgroup v-if="events.length" :label="t('eventsNav')">
                  <option v-for="event in events" :key="event.id" :value="'evento:'+event.id">{{ event.nombre }}</option>
                </optgroup>
              </select>
            </label>
            <label v-if="purpose!=='menor'">{{ t('codeLimit') }}
              <input v-model="draft.limite" type="number" min="1" max="2147483647" :placeholder="t('uiCodesUnlimited')">
            </label>
          </div>
        </div>
        <div v-if="purpose==='menor'" class="codes-fieldset">
          <div class="codes-subheading"><span>—</span><strong>Menor autorizado</strong></div>
          <p class="codes-muted">El código corresponde únicamente al menor indicado. Pastoral debe haber validado su autorización. Será de un solo uso, con 24 caracteres aleatorios y una vigencia máxima de 7 días.</p>
          <div class="codes-fields-grid">
            <label>Tipo de documento del menor
              <select v-model="minorDraft.tipo_documento_id" class="language-select" required>
                <option value="">Seleccionar tipo</option>
                <option v-for="doc in minorTypes" :key="doc.id" :value="doc.id">{{ doc.nombre }}</option>
              </select>
            </label>
            <label>Número de documento del menor
              <input v-model.trim="minorDraft.documento" type="text" maxlength="80" required
                autocomplete="off" placeholder="Documento registrado">
            </label>
          </div>
        </div>
        <div class="codes-fieldset">
          <div class="codes-subheading"><span>02</span><strong>{{ t('uiCodesValidity') }}</strong></div>
          <div class="codes-fields-grid">
            <label>{{ t('startedAt') }} <small>({{ zone }})</small>
              <input v-model="draft.inicio" type="datetime-local" required>
            </label>
            <label>{{ t('finishedAt') }} <small>({{ zone }})</small>
              <input v-model="draft.fin" type="datetime-local" required>
            </label>
          </div>
        </div>
        <div v-if="purpose!=='menor'" class="codes-fieldset">
          <div class="codes-subheading"><span>03</span><strong>{{ t('uiCodesIdentifier') }}</strong></div>
          <div class="codes-fields-grid codes-fields-grid--code">
            <div class="code-field">
              <label for="code-input">{{ t('code') }} <span class="code-optional">({{ t('codeOptional') }})</span></label>
              <input id="code-input" :value="draft.codigo" autocomplete="off" autocapitalize="characters"
                spellcheck="false" :maxlength="MAX_CODE_LENGTH" :minlength="MIN_CODE_LENGTH"
                pattern="[A-Z0-9]{6,32}" :placeholder="t('codePlaceholder')"
                @input="draft.codigo = normalizeCode($event.target.value); $event.target.value = draft.codigo">
              <small>{{ t('codeFormat') }}</small>
            </div>
            <div class="codes-random-panel">
              <label class="code-length">{{ t('randomCodeLength') }}
                <input v-model.number="draft.longitud" type="number" :min="MIN_CODE_LENGTH" :max="MAX_CODE_LENGTH" required>
              </label>
              <button class="button button-secondary" type="button" :disabled="busy" @click="fillRandomCode">↻ {{ t('randomCode') }}</button>
            </div>
          </div>
        </div>
        <div class="codes-create-footer">
          <p>{{ purpose==='menor' ? 'El código se muestra una sola vez al crearlo. Compártelo de manera privada.' : t('uiCodesAutomatic') }}</p>
          <button class="button button-primary" type="submit" :disabled="busy">＋ {{ t('createCode') }}</button>
        </div>
      </form>
    </section>

    <section v-if="generated" class="codes-section codes-preview" :aria-label="t('codeDetails')">
      <div class="code-preview-heading">
        <div><span class="codes-overline">{{ t('uiCodesSelected') }}</span><h4>{{ t('codeDetails') }}</h4>
          <p>{{ generated.evento || t('selfRegistration') }} · #{{ generated.id }}</p></div>
        <button type="button" class="button button-secondary" @click="generated = null" :aria-label="t('cancel')">×</button>
      </div>
      <p v-if="!generated.codigo" class="code-legacy">{{ t('codeNotRecoverable') }}</p>
      <div v-else class="code-preview-grid">
        <div class="code-preview-values">
          <div class="code-value">
            <div class="code-value-heading"><span>{{ t('code') }}</span>
              <button class="button button-secondary" type="button" @click="copyValue(generated.codigo)">{{ t('copy') }}</button></div>
            <strong>{{ generated.codigo }}</strong>
          </div>
          <div v-if="generated.enlace" class="code-value">
            <div class="code-value-heading"><span>{{ t('shareLink') }}</span>
              <button class="button button-secondary" type="button" @click="copyValue(generated.enlace)">{{ t('copy') }}</button></div>
            <a :href="generated.enlace" target="_blank" rel="noopener noreferrer">{{ generated.enlace }}</a>
          </div>
          <p v-else class="codes-muted">{{ t('eventCodeHint') }}</p>
        </div>
        <div class="code-qr"><canvas ref="canvas" role="img" :aria-label="t('codeQr')"></canvas><span>{{ t('codeQr') }}</span></div>
      </div>
    </section>

    <section class="codes-section codes-list" aria-labelledby="codes-list-heading">
      <div class="codes-section-heading codes-list-heading">
        <div class="codes-section-icon" aria-hidden="true">▤</div>
        <div><span class="codes-overline">{{ t('uiCodesHistory') }}</span><h4 id="codes-list-heading">{{ t('uiCodesRegistered') }}</h4>
          <p>{{ t('uiCodesRegisteredLead') }}</p></div>
        <span class="codes-list-count">{{ items.length }} {{ t('uiCodesVisible') }}</span>
      </div>
      <div v-if="minorCodes.length" class="codes-minor-list">
        <h5>Códigos de consulta de abonos de menores</h5>
        <p class="codes-muted">El secreto no se puede recuperar una vez cerrada su creación. Puedes revocarlo en cualquier momento.</p>
        <ul class="codes-cards">
          <li v-for="item in minorCodes" :key="'menor-'+item.id" class="codes-card">
            <div class="codes-card-top">
              <span class="codes-card-id">#{{ item.id }} · Consulta financiera de menor</span>
              <span class="codes-status" :class="'codes-status--'+codeState(item)">{{ stateLabels[codeState(item)] }}</span>
            </div>
            <h5>{{ item.nombre }}</h5>
            <div class="codes-card-info">
              <div><span>Inicio</span><strong>{{ shortDate(item.inicio) }}</strong></div>
              <div><span>Fin</span><strong>{{ shortDate(item.fin) }}</strong></div>
            </div>
            <p class="codes-muted">Usos: {{ item.usos }} / 1</p>
            <button v-if="!item.revocado" type="button" class="button button-secondary codes-revoke-button"
              :disabled="busy" @click="revoke = item.id; revokeMinor=true; reason=''">Revocar código</button>
            <form v-if="revoke === item.id && revokeMinor" class="codes-revoke-form" @submit.prevent="revokeCode">
              <label>Motivo de revocación <input v-model.trim="reason" maxlength="1000" required></label>
              <div class="codes-revoke-actions">
                <button class="button button-primary" type="submit" :disabled="busy">Confirmar revocación</button>
                <button class="button button-secondary" type="button" @click="revoke=null">Cancelar</button>
              </div>
            </form>
          </li>
        </ul>
      </div>
      <button v-if="minorCodes.length && minorOffset !== null" type="button"
        class="button button-secondary codes-more" :disabled="busy"
        @click="run(()=>loadMinorCodes(false))">Cargar más códigos de menores</button>
      <p v-if="!busy && !items.length && !minorCodes.length" class="codes-empty">{{ t('uiCodesEmpty') }}</p>
      <ul v-if="items.length" class="codes-cards">
        <li v-for="item in items" :key="item.id" class="codes-card">
          <div class="codes-card-top">
            <span class="codes-card-id">#{{ item.id }}</span>
            <span class="codes-status" :class="'codes-status--' + codeState(item)">{{ stateLabels[codeState(item)] }}</span>
          </div>
          <h5>{{ item.evento || t('selfRegistration') }}</h5>
          <div class="codes-card-info">
            <div><span>{{ t('uiCodesStart') }}</span><strong>{{ shortDate(item.inicio) }}</strong></div>
            <div><span>{{ t('uiCodesEnd') }}</span><strong>{{ shortDate(item.fin) }}</strong></div>
          </div>
          <div class="codes-usage">
            <div><span>{{ t('codeUses') }}</span><strong>{{ item.usos }}{{ item.limite ? ' / ' + item.limite : ' · ∞' }}</strong></div>
            <div v-if="item.limite" class="codes-usage-track" :aria-label="`${item.usos} de ${item.limite} usos`">
              <span :style="{ width: Math.min(100, item.usos / item.limite * 100) + '%' }"></span>
            </div>
          </div>
          <p v-if="item.revocado" class="codes-revoked-note">{{ t('disabled') }} · {{ shortDate(item.revocado) }}</p>
          <div class="code-list-actions">
            <button type="button" class="button button-secondary" :disabled="busy" @click="showDetails(item)">◉ {{ t('viewCodeDetails') }}</button>
            <button v-if="!item.revocado" type="button" class="button button-secondary codes-revoke-button"
              :disabled="busy" @click="revoke = item.id; revokeMinor=false; reason = ''">{{ t('revokeCode') }}</button>
          </div>
          <form v-if="revoke === item.id && !revokeMinor" class="codes-revoke-form" @submit.prevent="revokeCode">
            <label>{{ t('reason') }} <input v-model.trim="reason" maxlength="1000" required></label>
            <div class="codes-revoke-actions">
              <button class="button button-primary" type="submit" :disabled="busy">{{ t('revokeCode') }}</button>
              <button class="button button-secondary" type="button" :disabled="busy" @click="revoke = null">{{ t('cancel') }}</button>
            </div>
          </form>
        </li>
      </ul>
      <button v-if="items.length && offset !== null" type="button" class="button button-secondary codes-more"
        :disabled="busy" @click="run(() => load())">{{ t('more') }}</button>
    </section>
  </div>
</template>
