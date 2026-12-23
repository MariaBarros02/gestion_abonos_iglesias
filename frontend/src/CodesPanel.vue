<script setup>
import { computed, nextTick, onMounted, reactive, ref } from 'vue'

import { t } from './i18n.js'
import ActionNotice from './ActionNotice.vue'
import { DEFAULT_CODE_LENGTH, MAX_CODE_LENGTH, MIN_CODE_LENGTH, normalizeCode, randomCode } from './code-utils.js'

defineProps({ dateTime: { type: Intl.DateTimeFormat, required: true } })
const emit = defineEmits(['session-ended'])
const endpoint = '/api/v1/admin/codigos'
const busy = ref(false)
const notice = ref('')
const events = ref([])
const items = ref([])
const offset = ref(0)
const draft = reactive({ evento_id: '', inicio: '', fin: '', limite: '', codigo: '', longitud: DEFAULT_CODE_LENGTH })
const generated = ref(null)
const canvas = ref(null)
const revoke = ref(null)
const reason = ref('')
const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
function codeState(item) {
  if (item.revocado) return 'revocado'
  if (new Date(item.fin).getTime() <= Date.now()) return 'vencido'
  if (new Date(item.inicio).getTime() > Date.now()) return 'programado'
  if (item.limite && item.usos >= item.limite) return 'agotado'
  return 'activo'
}
const activeCount = computed(() => items.value.filter(item => codeState(item) === 'activo').length)
const revokedCount = computed(() => items.value.filter(item => item.revocado).length)
const stateLabels = { revocado: 'Revocado', vencido: 'Vencido', programado: 'Programado', agotado: 'Agotado', activo: 'Activo' }

async function request(url, method = 'GET', data) {
  const response = await fetch(url, method === 'GET' ? undefined : {
    method, headers: { 'Content-Type': 'application/json', 'X-Abonos-Request': '1' }, body: JSON.stringify(data),
  })
  if (response.status === 401 || response.status === 403) emit('session-ended')
  if (response.status === 204) return null
  if (response.status === 409) throw new Error('codeAlreadyExists')
  if (response.status === 422) throw new Error('invalidTechnicalDates')
  if (!response.ok) throw new Error('sessionFailed')
  return response.json()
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
    notice.value = ['invalidTechnicalDates', 'codeAlreadyExists'].includes(error.message) ? error.message : 'sessionFailed'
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
    const created = await request(endpoint, 'POST', {
      inicio: new Date(inicio).toISOString(), fin: new Date(fin).toISOString(), limite: limite || null,
      evento_id: evento_id || null, codigo: codigo || randomCode(Number(longitud)),
    })
    Object.assign(draft, { evento_id: '', inicio: '', fin: '', limite: '', codigo: '', longitud: DEFAULT_CODE_LENGTH })
    await load(true)
    await showDetails(items.value.find(item => item.id === created.id) || created)
    notice.value = 'saved'
  })
}

function revokeCode() {
  return run(async () => {
    const revokedId = revoke.value
    await request(`${endpoint}/${revokedId}/revocacion`, 'PATCH', { motivo: reason.value })
    const selectedId = generated.value?.id
    revoke.value = null
    reason.value = ''
    await load(true)
    if (selectedId === revokedId) await showDetails(items.value.find(item => item.id === selectedId) || generated.value)
    notice.value = 'saved'
  })
}

onMounted(() => run(async () => {
  const [choices] = await Promise.all([request(endpoint + '/eventos'), load(true)])
  events.value = choices
}))
</script>

<template>
  <div class="codes-workspace" :aria-busy="busy">
    <header class="codes-hero">
      <div class="codes-hero-content">
        <span class="codes-overline">ACCESO Y PARTICIPACIÓN</span>
        <h3>Gestión de códigos</h3>
        <p>Crea accesos seguros, comparte enlaces de inscripción y supervisa los usos y la vigencia de cada código.</p>
      </div>
      <div class="codes-hero-mark" aria-hidden="true">#</div>
    </header>

    <ActionNotice v-if="notice" :code="notice">{{ t(notice) }}</ActionNotice>

    <div class="codes-stats" aria-label="Resumen de códigos cargados">
      <div class="codes-stat"><span>Códigos mostrados</span><strong>{{ items.length }}</strong><small>En el listado actual</small></div>
      <div class="codes-stat codes-stat--active"><span>Activos</span><strong>{{ activeCount }}</strong><small>Listos para utilizarse</small></div>
      <div class="codes-stat codes-stat--revoked"><span>Revocados</span><strong>{{ revokedCount }}</strong><small>Accesos deshabilitados</small></div>
    </div>

    <section class="codes-section codes-create" aria-labelledby="codes-new-heading">
      <div class="codes-section-heading">
        <div class="codes-section-icon" aria-hidden="true">＋</div>
        <div><span class="codes-overline">NUEVO ACCESO</span><h4 id="codes-new-heading">Crear código</h4>
          <p>Define el destino, el período de uso y la cantidad máxima de accesos permitidos.</p></div>
      </div>
      <form class="codes-create-form" @submit.prevent="create">
        <div class="codes-fieldset">
          <div class="codes-subheading"><span>01</span><strong>Destino y límite</strong></div>
          <div class="codes-fields-grid">
            <label>{{ t('codePurpose') }}
              <select v-model="draft.evento_id" class="language-select">
                <option value="">{{ t('selfRegistration') }}</option>
                <option v-for="event in events" :key="event.id" :value="event.id">{{ event.nombre }}</option>
              </select>
            </label>
            <label>{{ t('codeLimit') }}
              <input v-model="draft.limite" type="number" min="1" max="2147483647" placeholder="Sin límite">
            </label>
          </div>
        </div>
        <div class="codes-fieldset">
          <div class="codes-subheading"><span>02</span><strong>Período de validez</strong></div>
          <div class="codes-fields-grid">
            <label>{{ t('startedAt') }} <small>({{ zone }})</small>
              <input v-model="draft.inicio" type="datetime-local" required>
            </label>
            <label>{{ t('finishedAt') }} <small>({{ zone }})</small>
              <input v-model="draft.fin" type="datetime-local" required>
            </label>
          </div>
        </div>
        <div class="codes-fieldset">
          <div class="codes-subheading"><span>03</span><strong>Identificador del código</strong></div>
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
          <p>Si dejas el código vacío, se generará uno automáticamente al guardarlo.</p>
          <button class="button button-primary" type="submit" :disabled="busy">＋ {{ t('createCode') }}</button>
        </div>
      </form>
    </section>

    <section v-if="generated" class="codes-section codes-preview" :aria-label="t('codeDetails')">
      <div class="code-preview-heading">
        <div><span class="codes-overline">CÓDIGO SELECCIONADO</span><h4>{{ t('codeDetails') }}</h4>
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
        <div><span class="codes-overline">HISTORIAL DE ACCESOS</span><h4 id="codes-list-heading">Códigos registrados</h4>
          <p>Consulta los usos y la vigencia de los accesos generados.</p></div>
        <span class="codes-list-count">{{ items.length }} visibles</span>
      </div>
      <p v-if="!busy && !items.length" class="codes-empty">Todavía no hay códigos registrados. Crea uno usando el formulario anterior.</p>
      <ul v-if="items.length" class="codes-cards">
        <li v-for="item in items" :key="item.id" class="codes-card">
          <div class="codes-card-top">
            <span class="codes-card-id">#{{ item.id }}</span>
            <span class="codes-status" :class="'codes-status--' + codeState(item)">{{ stateLabels[codeState(item)] }}</span>
          </div>
          <h5>{{ item.evento || t('selfRegistration') }}</h5>
          <div class="codes-card-info">
            <div><span>Inicio</span><strong>{{ dateTime.format(new Date(item.inicio)) }}</strong></div>
            <div><span>Finalización</span><strong>{{ dateTime.format(new Date(item.fin)) }}</strong></div>
          </div>
          <div class="codes-usage">
            <div><span>{{ t('codeUses') }}</span><strong>{{ item.usos }}{{ item.limite ? ' / ' + item.limite : ' · ∞' }}</strong></div>
            <div v-if="item.limite" class="codes-usage-track" :aria-label="`${item.usos} de ${item.limite} usos`">
              <span :style="{ width: Math.min(100, item.usos / item.limite * 100) + '%' }"></span>
            </div>
          </div>
          <p v-if="item.revocado" class="codes-revoked-note">{{ t('disabled') }} · {{ dateTime.format(new Date(item.revocado)) }}</p>
          <div class="code-list-actions">
            <button type="button" class="button button-secondary" :disabled="busy" @click="showDetails(item)">◉ {{ t('viewCodeDetails') }}</button>
            <button v-if="!item.revocado" type="button" class="button button-secondary codes-revoke-button"
              :disabled="busy" @click="revoke = item.id; reason = ''">{{ t('revokeCode') }}</button>
          </div>
          <form v-if="revoke === item.id" class="codes-revoke-form" @submit.prevent="revokeCode">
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
