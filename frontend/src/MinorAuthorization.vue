<script setup>
import { computed, nextTick, onMounted, reactive, ref } from 'vue'

import { t } from './i18n.js'
import ActionNotice from './ActionNotice.vue'
import { policyAt } from './minor-policy.js'

defineProps({ dateTime: { type: Intl.DateTimeFormat, required: true } })
const emit = defineEmits(['session-ended'])
const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
const blank = () => ({
  documento: '', tipo_documento_id: '', nombres: '', apellidos: '', nacimiento: '', genero: 'NR',
  autorizada: '', medio: 'presencial', representante_nombre: '', representante_tipo_id: '',
  representante_documento: '', representante_relacion: 'madre', representante_telefono: '',
})
const data = reactive(blank())
const review = reactive({
  resultado: 'aprobado', motivo_rechazo: '', comprobada_representacion: false, comprobada_autorizacion: false,
})
const documentTypes = ref([])
const policies = ref([])
const items = ref([])
const approved = ref([])
const approvedOffset = ref(0)
const attest = reactive({ declaracion: '', comprobada_representacion: false, comprobada_autorizacion: false })
const offset = ref(0)
const selected = ref(null)
const reviewDialog = ref(null)
const editing = ref(false)
const loading = ref(false)
const feedback = ref('')
const effectivePolicy = computed(() => policyAt(policies.value, data.autorizada))
function currentLocalDateTime() {
  const now = new Date()
  return new Date(now.getTime() - now.getTimezoneOffset() * 60_000).toISOString().slice(0, 19)
}
const relations = [
  ['madre', 'mother'], ['padre', 'father'], ['tutor', 'guardian'], ['representante_legal', 'legalRepresentative'],
]
const relationLabel = Object.fromEntries(relations)
const errors = {
  autorizacion_menores_pendiente: 'authorizationGate',
  edad_o_fecha_invalida: 'invalidMinorDate',
  tipo_o_politica_invalida: 'invalidMinorPolicy',
  documento_no_disponible: 'minorDocumentUnavailable',
  no_pendiente: 'minorAlreadyReviewed',
  evidencia_incompleta: 'evidenceIncomplete',
  solicitud_menor_ya_existente: 'uiMinorExistingPending',
}

async function call(path, body) {
  const options = body ? {
    method: 'POST',
    headers: { 'X-Abonos-Request': '1', 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  } : undefined
  const response = await fetch(`/api/v1/admin/menores/${path}`, options)
  const result = await response.json()
  if (response.status === 401 || response.status === 403) emit('session-ended')
  if (!response.ok) throw new Error(errors[result.detail] || 'sessionFailed')
  return result
}

async function list(reset = true) {
  const page = await call(`solicitudes?offset=${reset ? 0 : offset.value}`)
  items.value = reset ? page.items : [...items.value, ...page.items]
  offset.value = page.siguiente_offset
}

async function listApproved(reset = true) {
  const page = await call(`autorizaciones?offset=${reset ? 0 : approvedOffset.value}`)
  approved.value = reset ? page.items : [...approved.value, ...page.items]
  approvedOffset.value = page.siguiente_offset
}

async function run(action) {
  loading.value = true
  feedback.value = ''
  try {
    await action()
  } catch (error) {
    feedback.value = t(error.message) ? error.message : 'sessionFailed'
  } finally {
    loading.value = false
  }
}

async function select(item) {
  feedback.value = ''
  selected.value = item
  Object.assign(review, {
    resultado: 'aprobado', motivo_rechazo: '', comprobada_representacion: false, comprobada_autorizacion: false,
  })
  await nextTick()
  reviewDialog.value?.showModal()
}

function closeReview() {
  reviewDialog.value?.close()
  selected.value = null
}

function register() {
  return run(async () => {
    if (!effectivePolicy.value) throw new Error('noPolicyAtAuthorizationDate')
    if (!attest.comprobada_representacion || !attest.comprobada_autorizacion || !attest.declaracion.trim()) {
      throw new Error('evidenceIncomplete')
    }
    await call('registro-autorizado', {
      ...data, ...attest, politica_id: effectivePolicy.value.id,
      autorizada: new Date(data.autorizada).toISOString(),
    })
    Object.assign(attest, { declaracion: '', comprobada_representacion: false, comprobada_autorizacion: false })
    Object.assign(data, blank())
    data.autorizada = currentLocalDateTime()
    editing.value = false
    await Promise.all([list(), listApproved()])
    feedback.value = 'saved'
  })
}

function validate() {
  return run(async () => {
    await call(`solicitudes/${selected.value.id}/validacion`, {
      ...review, motivo_rechazo: review.resultado === 'rechazado' ? review.motivo_rechazo : null,
    })
    closeReview()
    await Promise.all([list(), listApproved()])
    feedback.value = 'saved'
  })
}

onMounted(() => run(async () => {
  await Promise.all([list(), listApproved()])
  const [documents, versions] = await Promise.all([call('tipos-documento'), call('politicas')])
  documentTypes.value = documents
  policies.value = versions
  data.autorizada = currentLocalDateTime()
}))
</script>

<template>
  <section class="listing space-y-4" :aria-busy="loading">
    <header class="admin-info-banner admin-info-banner--minor">
      <span class="admin-info-banner-icon" aria-hidden="true">♧</span>
      <div><h2>{{ t('minorAuthorization') }}</h2><p>{{ t('uiMinorBannerLead') }}</p></div>
    </header>
    <div class="minor-heading-actions">
        <button class="button button-primary" type="button" :disabled="loading || !policies.length || !documentTypes.length"
          @click="editing = !editing">{{ t('minorIntake') }}</button>
      </div>
    <ActionNotice v-if="feedback" :code="feedback">{{ t(feedback) }}</ActionNotice>

    <form v-if="editing" class="info-panel access-card space-y-3" @submit.prevent="register">
      <div class="grid gap-4 sm:grid-cols-2">
        <label>{{ t('firstNames') }} <input v-model.trim="data.nombres" maxlength="160" required></label>
        <label>{{ t('lastNames') }} <input v-model.trim="data.apellidos" maxlength="160" required></label>
        <label>{{ t('minorDocumentType') }} <select v-model.number="data.tipo_documento_id" class="language-select block" required>
          <option disabled value="">{{ t('choose') }}</option><option v-for="type in documentTypes" :key="type.id" :value="type.id">{{ type.nombre }}</option>
        </select></label>
        <label>{{ t('minorDocument') }} <input v-model.trim="data.documento" maxlength="160" required></label>
        <label>{{ t('birthDate') }} <input v-model="data.nacimiento" type="date" required></label>
        <label>{{ t('gender') }}
          <select v-model="data.genero" class="language-select block">
            <option value="F">{{ t('female') }}</option><option value="M">{{ t('male') }}</option><option value="NR">{{ t('noAnswer') }}</option>
          </select>
        </label>
        <label>{{ t('representative') }} <input v-model.trim="data.representante_nombre" maxlength="160" required></label>
        <label>{{ t('relation') }}
          <select v-model="data.representante_relacion" class="language-select block">
            <option v-for="[key, label] in relations" :key="key" :value="key">{{ t(label) }}</option>
          </select>
        </label>
        <label>{{ t('representativeType') }} <select v-model.number="data.representante_tipo_id" class="language-select block" required>
          <option disabled value="">{{ t('choose') }}</option><option v-for="type in documentTypes" :key="type.id" :value="type.id">{{ type.nombre }}</option>
        </select></label>
        <label>{{ t('representativeNumber') }} <input v-model.trim="data.representante_documento" maxlength="160" required></label>
        <label>{{ t('representativePhone') }} <input v-model.trim="data.representante_telefono" type="tel" maxlength="160" required></label>
        <label>{{ t('authorizationDate') }} ({{ zone }})
          <input v-model="data.autorizada" type="datetime-local" step="1" required>
        </label>
        <p class="minor-effective-policy">{{ t('policyVersion') }}: <strong>{{ effectivePolicy?.version || t('noPolicyAtAuthorizationDate') }}</strong></p>
        <label>{{ t('method') }}
          <select v-model="data.medio" class="language-select block">
            <option value="presencial">{{ t('inPerson') }}</option>
            <option value="declaracion_digital">{{ t('digital') }}</option>
          </select>
        </label>
      </div>
      <fieldset class="minor-consent-evidence">
        <legend>{{ t('uiMinorConsentTitle') }}</legend>
        <p>{{ t('uiMinorConsentHelp') }}</p>
        <label class="minor-consent-check"><input v-model="attest.comprobada_representacion" type="checkbox" required>
          <span>{{ t('verifiedRepresentative') }}</span></label>
        <label class="minor-consent-check"><input v-model="attest.comprobada_autorizacion" type="checkbox" required>
          <span>{{ t('uiMinorConsentConfirmation') }}</span></label>
        <label class="minor-consent-declaration">{{ t('uiMinorConsentEvidence') }}
          <textarea v-model.trim="attest.declaracion" rows="3" minlength="8" maxlength="4000" required
            :placeholder="t('uiMinorConsentPlaceholder')"></textarea></label>
      </fieldset>
      <button class="button button-primary" type="submit"
        :disabled="loading || !effectivePolicy || !attest.comprobada_representacion || !attest.comprobada_autorizacion || !attest.declaracion.trim()">{{ t('uiMinorRegisterAuthorized') }}</button>
    </form>

    <section class="minor-authorizations-approved" aria-labelledby="minor-approved-heading">
      <div class="minor-list-heading"><h3 id="minor-approved-heading">{{ t('uiMinorApprovedTitle') }}</h3>
        <p>{{ t('uiMinorApprovedHelp') }}</p></div>
      <ul v-if="approved.length" class="minor-authorization-cards">
        <li v-for="item in approved" :key="item.id" class="listing-card minor-approved-card">
          <div class="minor-approved-card-head"><strong>{{ item.nombre }} · {{ item.edad }}</strong>
            <span class="minor-approved-badge">{{ t('uiMinorApprovedBadge') }}</span></div>
          <p>{{ t('representative') }} · {{ item.representante }} ({{ t(relationLabel[item.representante_relacion]) }})</p>
          <p>{{ t('authorizationDate') }} · {{ dateTime.format(new Date(item.autorizada)) }}</p>
        </li>
      </ul>
      <p v-else-if="!loading" class="admin-empty-state">{{ t('uiMinorNoApproved') }}</p>
      <button v-if="approved.length && approvedOffset !== null" type="button" class="button button-secondary"
        :disabled="loading" @click="run(() => listApproved(false))">{{ t('more') }}</button>
    </section>
    <section class="minor-pending-history" aria-labelledby="minor-history-heading">
      <div class="minor-list-heading"><h3 id="minor-history-heading">{{ t('uiMinorLegacyTitle') }}</h3>
        <p>{{ t('uiMinorLegacyHelp') }}</p></div>
    <ul v-if="items.length" class="space-y-3">
      <li v-for="item in items" :key="item.id" class="listing-card">
        <h3>{{ item.nombre }} · {{ item.edad }}</h3>
        <p>{{ t('representative') }} · {{ item.representante }} ({{ t(relationLabel[item.representante_relacion]) }})</p>
        <p>{{ t('authorizationDate') }} · {{ dateTime.format(new Date(item.autorizada)) }}</p>
        <p v-if="item.ultimo_resultado === 'rechazado'">{{ t('rejected') }}</p>
        <button v-else type="button" class="text-button" :disabled="loading" @click="select(item)">{{ t('reviewMinor') }}</button>
      </li>
    </ul>
    <p v-else-if="!loading" class="admin-empty-state">{{ t('noAdminItems') }}</p>
    <button v-if="items.length && offset !== null" type="button" class="text-button" :disabled="loading"
      @click="run(() => list(false))">{{ t('more') }}</button>
    </section>

    <dialog ref="reviewDialog" class="member-dialog minor-review-dialog" aria-labelledby="minor-review-title"
      @close="selected = null" @cancel="selected = null">
      <form v-if="selected" class="access-card space-y-3" @submit.prevent="validate">
        <div class="member-dialog-heading"><h3 id="minor-review-title">{{ t('reviewMinor') }} · {{ selected.nombre }}</h3>
          <button type="button" class="button button-secondary" :aria-label="t('cancel')" @click="closeReview">×</button></div>
        <p v-if="feedback" class="minor-modal-error" role="alert">{{ t(feedback) }}</p>
        <label>{{ t('result') }}
          <select v-model="review.resultado" class="language-select block">
            <option value="aprobado">{{ t('approveActivate') }}</option><option value="rechazado">{{ t('reject') }}</option>
          </select>
        </label>
        <label v-if="review.resultado === 'rechazado'">{{ t('rejectionReason') }}
          <textarea v-model.trim="review.motivo_rechazo" maxlength="4000" required rows="3"></textarea>
        </label>
        <template v-else>
          <label class="flex! items-center gap-2"><input v-model="review.comprobada_representacion" type="checkbox"
              class="w-auto! min-h-0!" required> {{ t('verifiedRepresentative') }}</label>
          <label class="flex! items-center gap-2"><input v-model="review.comprobada_autorizacion" type="checkbox"
              class="w-auto! min-h-0!" required> {{ t('verifiedConsent') }}</label>
        </template>
        <div class="member-dialog-actions">
          <button class="button button-secondary" type="button" :disabled="loading" @click="closeReview">{{ t('cancel') }}</button>
          <button class="button button-primary" type="submit" :disabled="loading">{{ t('save') }}</button>
        </div>
      </form>
    </dialog>
  </section>
</template>
