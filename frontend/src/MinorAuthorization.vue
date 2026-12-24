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
const documentTypes = ref([])
const policies = ref([])
const approved = ref([])
const approvedOffset = ref(0)
const pendingItems = ref([])
const pendingOffset = ref(0)
const pendingError = ref('')
const selected = ref(null)
const reviewDialog = ref(null)
const review = reactive({ resultado: 'aprobado', motivo_rechazo: '', comprobada_representacion: false, comprobada_autorizacion: false })
const attest = reactive({ declaracion: '', comprobada_representacion: false, comprobada_autorizacion: false })
const registerDialog = ref(null)
let registrationTrigger = null
const formError = ref('')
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

async function listApproved(reset = true) {
  const page = await call(`autorizaciones?offset=${reset ? 0 : approvedOffset.value}`)
  approved.value = reset ? page.items : [...approved.value, ...page.items]
  approvedOffset.value = page.siguiente_offset
}

async function listPending(reset = true) {
  pendingError.value = ''
  try {
    const page = await call(`solicitudes?offset=${reset ? 0 : pendingOffset.value}`)
    pendingItems.value = reset ? page.items : [...pendingItems.value, ...page.items]
    pendingOffset.value = page.siguiente_offset
  } catch (error) {
    pendingError.value = error.message || 'sessionFailed'
  }
}
async function openReview(item) {
  selected.value = item
  Object.assign(review, { resultado: 'aprobado', motivo_rechazo: '', comprobada_representacion: false, comprobada_autorizacion: false })
  formError.value = ''
  await nextTick()
  reviewDialog.value?.showModal()
}
function closeReview() { if (!loading.value) reviewDialog.value?.close() }
async function validateReview() {
  if (loading.value || !selected.value) return
  loading.value = true
  formError.value = ''
  try {
    await call(`solicitudes/${selected.value.id}/validacion`, {
      ...review, motivo_rechazo: review.resultado === 'rechazado' ? review.motivo_rechazo : null,
    })
    reviewDialog.value?.close()
    feedback.value = 'saved'
    await Promise.all([listPending(), listApproved()])
  } catch (error) {
    formError.value = error.message || 'sessionFailed'
  } finally { loading.value = false }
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

async function openRegistration() {
  registrationTrigger = document.activeElement
  formError.value = ''
  await nextTick()
  registerDialog.value?.showModal()
  registerDialog.value?.querySelector('input, select, textarea')?.focus()
}
function restoreRegistrationFocus() {
  registrationTrigger?.focus?.()
  registrationTrigger = null
}
function closeRegistration() { if (!loading.value) registerDialog.value?.close() }
function register() {
  if (loading.value) return
  loading.value = true
  formError.value = ''
  return (async () => {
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
    registerDialog.value?.close()
    feedback.value = 'saved'
    await listApproved()
  })().catch(error => { formError.value = error.message || 'sessionFailed' })
    .finally(() => { loading.value = false })
}

onMounted(() => run(async () => {
  await Promise.all([listApproved(), listPending()])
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
    <section class="minor-pending-history" aria-labelledby="minor-pending-heading">
      <div class="minor-list-heading">
        <h3 id="minor-pending-heading">Autorizaciones pendientes <span class="member-ministry-counter">({{ pendingItems.length }}{{ pendingOffset !== null ? '+' : '' }})</span></h3>
        <p>Revisa las autorizaciones que requieren validación administrativa. La inscripción por sí sola no implica consentimiento.</p>
      </div>
      <p v-if="pendingError" class="minor-modal-error" role="alert">{{ t(pendingError) }}
        <button class="button button-secondary" type="button" :disabled="loading" @click="listPending()">{{ t('retry') }}</button>
      </p>
      <ul v-if="pendingItems.length" class="minor-authorization-cards">
        <li v-for="item in pendingItems" :key="item.id" class="listing-card minor-approved-card">
          <div class="minor-approved-card-head">
            <strong>{{ item.nombre }} · {{ item.edad }}</strong>
            <span class="account-status account-status--pendiente">{{ t('pending') }}</span>
          </div>
          <p>{{ t('representative') }} · {{ item.representante }} ({{ t(relationLabel[item.representante_relacion]) }})</p>
          <p>{{ t('authorizationDate') }} · {{ dateTime.format(new Date(item.autorizada)) }}</p>
          <button class="button button-secondary" type="button" :disabled="loading" @click="openReview(item)">{{ t('reviewMinor') }}</button>
        </li>
      </ul>
      <p v-else-if="!loading && !pendingError" class="admin-empty-state">No hay autorizaciones pendientes.</p>
      <button v-if="pendingItems.length && pendingOffset !== null" type="button" class="button button-secondary"
        :disabled="loading" @click="listPending(false)">{{ t('more') }}</button>
    </section>

    <dialog ref="reviewDialog" class="member-dialog minor-review-dialog" aria-labelledby="minor-review-title"
      @close="selected = null" @cancel="loading && $event.preventDefault()">
      <form v-if="selected" class="access-card space-y-3" @submit.prevent="validateReview">
        <div class="member-dialog-heading">
          <h3 id="minor-review-title">{{ t('reviewMinor') }} · {{ selected.nombre }}</h3>
          <button type="button" class="button button-secondary" :disabled="loading" :aria-label="t('cancel')" @click="closeReview">×</button>
        </div>
        <p v-if="formError" class="minor-modal-error" role="alert">{{ t(formError) }}</p>
        <p>{{ t('representative') }}: {{ selected.representante }}</p>
        <label>{{ t('result') }}
          <select v-model="review.resultado" class="language-select block" :disabled="loading">
            <option value="aprobado">{{ t('approveActivate') }}</option>
            <option value="rechazado">{{ t('reject') }}</option>
          </select>
        </label>
        <label v-if="review.resultado === 'rechazado'">{{ t('rejectionReason') }}
          <textarea v-model.trim="review.motivo_rechazo" rows="3" maxlength="4000" required></textarea>
        </label>
        <template v-else>
          <label class="minor-consent-check"><input v-model="review.comprobada_representacion" type="checkbox" required>
            <span>{{ t('verifiedRepresentative') }}</span></label>
          <label class="minor-consent-check"><input v-model="review.comprobada_autorizacion" type="checkbox" required>
            <span>{{ t('verifiedConsent') }}</span></label>
        </template>
        <div class="member-dialog-actions">
          <button class="button button-secondary" type="button" :disabled="loading" @click="closeReview">{{ t('cancel') }}</button>
          <button class="button button-primary" type="submit"
            :disabled="loading || (review.resultado === 'aprobado' && (!review.comprobada_representacion || !review.comprobada_autorizacion))">{{ t('save') }}</button>
        </div>
      </form>
    </dialog>

    <section class="minor-authorizations-approved" aria-labelledby="minor-approved-heading">
    <ActionNotice v-if="feedback" :code="feedback">{{ t(feedback) }}</ActionNotice>

    <div class="minor-list-heading minor-list-heading--with-action">
      <div><h3 id="minor-approved-heading">{{ t('uiMinorApprovedTitle') }}</h3><p>{{ t('uiMinorApprovedHelp') }}</p></div>
      <button class="button button-primary" type="button" :disabled="loading || !policies.length || !documentTypes.length"
        @click="openRegistration">{{ t('minorIntake') }}</button>
    </div>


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

    <dialog ref="registerDialog" class="member-dialog minor-registration-dialog" aria-labelledby="minor-registration-title"
      @cancel="loading && $event.preventDefault()" @close="restoreRegistrationFocus">
<form class="access-card minor-registration-form space-y-3" @submit.prevent="register">
      <div class="member-dialog-heading minor-registration-heading"><div><h3 id="minor-registration-title">{{ t('minorIntake') }}</h3><p>{{ t('uiMinorConsentHelp') }}</p></div>
        <button type="button" class="button button-secondary" :aria-label="t('cancel')" :disabled="loading" @click="closeRegistration">×</button></div>
      <p v-if="formError" class="minor-modal-error" role="alert">{{ t(formError) }}</p>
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
      <div class="member-dialog-actions">
        <button type="button" class="button button-secondary" :disabled="loading" @click="closeRegistration">{{ t('cancel') }}</button>
        <button class="button button-primary" type="submit"
          :disabled="loading || !effectivePolicy || !attest.comprobada_representacion || !attest.comprobada_autorizacion || !attest.declaracion.trim()">{{ t('uiMinorRegisterAuthorized') }}</button>
      </div>
    </form>
    </dialog>


  </section>
</template>
