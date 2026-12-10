<script setup>
import { nextTick, onMounted, reactive, ref } from 'vue'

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
  <div class="space-y-4" :aria-busy="busy">
    <ActionNotice v-if="notice" :code="notice">{{ t(notice) }}</ActionNotice>
    <form class="info-panel access-card space-y-3" @submit.prevent="create">
      <div class="grid gap-3 sm:grid-cols-2">
        <label>{{ t('codePurpose') }} <select v-model="draft.evento_id" class="language-select">
          <option value="">{{ t('selfRegistration') }}</option>
          <option v-for="event in events" :key="event.id" :value="event.id">{{ event.nombre }}</option>
        </select></label>
        <label>{{ t('codeLimit') }} <input v-model="draft.limite" type="number" min="1" max="2147483647"></label>
        <label>{{ t('startedAt') }} ({{ zone }}) <input v-model="draft.inicio" type="datetime-local" required></label>
        <label>{{ t('finishedAt') }} ({{ zone }}) <input v-model="draft.fin" type="datetime-local" required></label>
        <div class="code-field"><label for="code-input">{{ t('code') }} <span class="code-optional">({{ t('codeOptional') }})</span></label>
          <div class="code-entry">
            <input id="code-input" :value="draft.codigo" autocomplete="off" autocapitalize="characters" spellcheck="false"
              :maxlength="MAX_CODE_LENGTH" :minlength="MIN_CODE_LENGTH" pattern="[A-Z0-9]{6,32}" :placeholder="t('codePlaceholder')"
              @input="draft.codigo = normalizeCode($event.target.value); $event.target.value = draft.codigo">
            <label class="code-length">{{ t('randomCodeLength') }} <input v-model.number="draft.longitud" type="number" :min="MIN_CODE_LENGTH" :max="MAX_CODE_LENGTH" required></label>
            <button class="button button-secondary" type="button" :disabled="busy" @click="fillRandomCode">{{ t('randomCode') }}</button>
          </div>
          <small>{{ t('codeFormat') }}</small>
        </div>
      </div>
      <button class="button button-primary" type="submit" :disabled="busy">{{ t('createCode') }}</button>
    </form>
    <section v-if="generated" class="info-panel access-card code-preview" :aria-label="t('codeDetails')">
      <div class="code-preview-heading">
        <div><h2>{{ t('codeDetails') }}</h2><p>{{ generated.evento || t('selfRegistration') }} #{{ generated.id }}</p></div>
        <button type="button" class="button button-secondary" @click="generated = null" :aria-label="t('cancel')">×</button>
      </div>
      <p v-if="!generated.codigo" class="code-legacy">{{ t('codeNotRecoverable') }}</p>
      <div v-else class="code-preview-grid">
        <div class="code-preview-values">
          <div class="code-value"><div class="code-value-heading"><span>{{ t('code') }}</span><button class="button button-secondary" type="button" @click="copyValue(generated.codigo)">{{ t('copy') }}</button></div><strong>{{ generated.codigo }}</strong></div>
          <div v-if="generated.enlace" class="code-value"><div class="code-value-heading"><span>{{ t('shareLink') }}</span><button class="button button-secondary" type="button" @click="copyValue(generated.enlace)">{{ t('copy') }}</button></div>
            <a :href="generated.enlace" target="_blank" rel="noopener noreferrer">{{ generated.enlace }}</a></div>
          <p v-else>{{ t('eventCodeHint') }}</p>
        </div>
        <div class="code-qr"><canvas ref="canvas" role="img" :aria-label="t('codeQr')"></canvas><span>{{ t('codeQr') }}</span></div>
      </div>
    </section>
    <p v-if="!busy && !items.length" class="admin-empty-state">{{ t('noAdminItems') }}</p>
    <ul class="space-y-3">
      <li v-for="item in items" :key="item.id" class="listing-card">
        <h3>{{ item.evento || t('selfRegistration') }} #{{ item.id }}</h3>
        <p>{{ dateTime.format(new Date(item.inicio)) }} · {{ dateTime.format(new Date(item.fin)) }}</p>
        <p>{{ t('codeUses') }} {{ item.usos }}<span v-if="item.limite"> / {{ item.limite }}</span></p>
        <p v-if="item.revocado">{{ t('disabled') }} · {{ dateTime.format(new Date(item.revocado)) }}</p>
        <div class="code-list-actions">
          <button type="button" class="button button-secondary" :disabled="busy" @click="showDetails(item)">{{ t('viewCodeDetails') }}</button>
          <button v-if="!item.revocado" type="button" class="button button-secondary" :disabled="busy" @click="revoke = item.id; reason = ''">{{ t('revokeCode') }}</button>
        </div>
        <form v-if="revoke === item.id" class="access-card space-y-3" @submit.prevent="revokeCode">
          <label>{{ t('reason') }} <input v-model.trim="reason" maxlength="1000" required></label>
          <button class="button button-primary" type="submit" :disabled="busy">{{ t('revokeCode') }}</button>
          <button class="text-button ms-3" type="button" :disabled="busy" @click="revoke = null">{{ t('cancel') }}</button>
        </form>
      </li>
    </ul>
    <button v-if="items.length && offset !== null" type="button" class="text-button" :disabled="busy" @click="run(() => load())">{{ t('more') }}</button>
  </div>
</template>
