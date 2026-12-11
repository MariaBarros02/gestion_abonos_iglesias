<script setup>
import { computed, nextTick, onMounted, onUnmounted, reactive, ref } from 'vue'

import { language, t } from './i18n.js'
import { ageOnDate } from './registrationAge.js'

defineProps({ privacyUrl: { type: String, required: true } })
const endpoint = '/api/v1/public/registro'
const config = ref(null)
const container = ref(null)
const captcha = ref('')
const state = ref('')
const notice = ref('')
const busy = ref(false)
const captchaError = ref(false)
const fields = reactive({
  tipo_documento_id: '', documento: '', nombres: '', apellidos: '', nacimiento: '', genero: 'NR', telefono: '', correo: '',
  ministerio_ids: [], acepta: false, codigo: new URLSearchParams(location.hash.slice(1)).get('codigo') || '',
})
if (location.hash.startsWith('#codigo=')) history.replaceState(history.state, '', location.pathname + location.search)
const representative = reactive({ nombre: '', tipo_documento_id: '', documento: '', relacion: '', telefono: '' })
const documents = computed(() => config.value?.catalogos.filter((item) => item.tipo === 'documento') || [])
const ministries = computed(() => config.value?.catalogos.filter((item) => item.tipo === 'ministerio') || [])
const age = computed(() => ageOnDate(fields.nacimiento, config.value?.fecha_actual))
const minor = computed(() => age.value !== null && age.value >= 0 && age.value < config.value.edad_mayoria)
const futureBirthDate = computed(() => age.value === -1)
const minorUnavailable = computed(() => minor.value && !config.value.menores_habilitados)
const errors = {
  codigo_invalido: 'codeInvalid', representante_requerido: 'needRepresentative', registro_no_disponible: 'registrationUnavailable',
  captcha_invalido: 'captchaFailed', captcha_no_disponible: 'captchaFailed', politica_actual_requerida: 'currentPolicyRequired',
  fecha_invalida: 'invalidMemberDate', catalogo_no_disponible: 'invalidMemberCatalog',
}
const inputs = [
  ['nombres', 'firstNames', 'text'], ['apellidos', 'lastNames', 'text'],
  ['nacimiento', 'birthDate', 'date'], ['telefono', 'phone', 'tel'], ['correo', 'email', 'email'],
]
let widget
let script
let disposed = false

function renderCaptcha() {
  if (disposed || !window.turnstile || !container.value) return
  try {
    widget = window.turnstile.render(container.value, {
      sitekey: config.value.sitio, action: 'autorregistro', language: language.value,
      callback: (token) => { captcha.value = token; captchaError.value = false },
      'expired-callback': () => { captcha.value = '' },
      'error-callback': () => { captcha.value = ''; captchaError.value = true; notice.value = 'captchaFailed' },
    })
  } catch {
    captchaError.value = true
    notice.value = 'captchaFailed'
  }
}

async function initCaptcha() {
  captchaError.value = false
  await nextTick()
  if (window.turnstile) {
    if (widget !== undefined) window.turnstile.remove(widget)
    widget = undefined
    renderCaptcha()
    return
  }
  script?.remove()
  script = document.createElement('script')
  script.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit'
  script.onload = renderCaptcha
  script.onerror = () => { captchaError.value = true; notice.value = 'captchaFailed'; script?.remove(); script = null }
  document.head.append(script)
}

async function load() {
  busy.value = true
  notice.value = ''
  try {
    const response = await fetch(endpoint)
    if (!response.ok) throw new Error()
    config.value = await response.json()
    if (!config.value.habilitado) return
    await initCaptcha()
  } catch {
    notice.value = 'failedContent'
  } finally {
    busy.value = false
  }
}

async function refreshInstructions(resetConsent = false) {
  const response = await fetch(endpoint)
  if (!response.ok) throw new Error('policy')
  config.value = await response.json()
  if (resetConsent) fields.acepta = false
}

async function submit() {
  if (futureBirthDate.value || minorUnavailable.value) {
    notice.value = futureBirthDate.value ? 'invalidMemberDate' : 'minorRegistrationUnavailable'
    return
  }
  busy.value = true
  notice.value = ''
  try {
    const response = await fetch(endpoint, {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Abonos-Request': '1' },
      body: JSON.stringify({
        ...fields, telefono: fields.telefono || null, correo: fields.correo || null,
        captcha: captcha.value, politica_id: config.value.politica.id, representante: minor.value ? { ...representative } : null,
      }),
    })
    const result = await response.json()
    if (!response.ok) {
      if (result.detail === 'politica_actual_requerida') await refreshInstructions(true)
      if (result.detail === 'representante_requerido') await refreshInstructions()
      notice.value = errors[result.detail] || 'registrationUnavailable'
      return
    }
    state.value = result.estado
  } catch {
    notice.value = 'sessionFailed'
  } finally {
    captcha.value = ''
    if (widget !== undefined) window.turnstile?.reset(widget)
    busy.value = false
  }
}

onMounted(load)
onUnmounted(() => {
  disposed = true
  if (widget !== undefined) window.turnstile?.remove(widget)
  script?.remove()
})
</script>

<template>
  <main id="contenido" class="self-registration registration-experience" tabindex="-1">
    <div class="page-width registration-page-width">
      <header class="registration-hero">
        <div class="registration-hero-copy">
          <span class="registration-eyebrow"><span class="registration-eyebrow-symbol" aria-hidden="true">✦</span>{{ t('registrationEyebrow') }}</span>
          <h1>{{ t('selfRegistration') }}</h1>
          <p class="registration-hero-lede">{{ t('registrationHeroTitle') }}</p>
          <p>{{ t('registrationHeroDescription') }}</p>
          <a class="registration-hero-back" :href="'/?lang=' + language">
            <span aria-hidden="true">←</span> {{ t('registrationBackPortal') }}
          </a>
        </div>
        <div class="registration-hero-decoration" aria-hidden="true">
          <div class="registration-art-circle registration-art-circle-outer"></div>
          <div class="registration-art-circle registration-art-circle-inner"></div>
          <span class="registration-art-mark">✦</span>
          <div class="registration-art-accent"></div>
        </div>
      </header>

      <div class="registration-layout">
        <aside class="registration-guide" aria-labelledby="registration-guide-heading">
          <div class="registration-guide-header">
            <span class="registration-guide-icon" aria-hidden="true">✧</span>
            <h2 id="registration-guide-heading">{{ t('registrationGuideTitle') }}</h2>
          </div>
          <ol class="registration-guide-list">
            <li>
              <span class="registration-guide-number" aria-hidden="true">01</span>
              <div><strong>{{ t('registrationGuideCode') }}</strong><p>{{ t('registrationGuideCodeText') }}</p></div>
            </li>
            <li>
              <span class="registration-guide-number" aria-hidden="true">02</span>
              <div><strong>{{ t('registrationGuideProfile') }}</strong><p>{{ t('registrationGuideProfileText') }}</p></div>
            </li>
            <li>
              <span class="registration-guide-number" aria-hidden="true">03</span>
              <div><strong>{{ t('registrationGuideSecurity') }}</strong><p>{{ t('registrationGuideSecurityText') }}</p></div>
            </li>
          </ol>
          <p class="registration-guide-privacy"><span aria-hidden="true">♢</span>{{ t('registrationGuidePrivacy') }}</p>
        </aside>

        <div class="registration-main-column">
          <div v-if="notice" class="registration-notice registration-inline-alert" role="alert">
            <span aria-hidden="true" class="registration-inline-alert-icon">!</span>
            <p>{{ t(notice) }}</p>
          </div>

          <section v-if="state" class="registration-state-card registration-state-success" role="status">
            <span class="registration-status-icon" aria-hidden="true">✓</span>
            <span class="account-status" :class="state === 'activo' ? 'account-status--activo' : 'account-status--pendiente'">
              {{ t(state === 'activo' ? 'active' : 'pending') }}
            </span>
            <h2>{{ t(state === 'activo' ? 'registrationActiveHeadline' : 'registrationPendingHeadline') }}</h2>
            <p class="registration-state-subtitle">{{ t(state === 'activo' ? 'registrationSubmitted' : 'minorRegistrationSubmitted') }}</p>
            <p>{{ t(state === 'activo' ? 'adultRegistrationNext' : 'minorRegistrationNext') }}</p>
            <a class="button button-primary registration-return-button" :href="'/?lang=' + language">
              {{ t('registrationBackPortal') }} <span aria-hidden="true">↗</span>
            </a>
          </section>

          <section v-else-if="config && !config.habilitado" class="registration-state-card" role="status">
            <span class="registration-status-icon registration-status-unavailable" aria-hidden="true">!</span>
            <h2>{{ t('registrationClosedHeadline') }}</h2>
            <p>{{ t('registrationClosed') }}</p>
            <p v-if="!config.politica">{{ t('registrationNeedsPolicy') }}</p>
            <p v-if="!config.sitio">{{ t('registrationNeedsCaptcha') }}</p>
            <a class="button button-secondary registration-return-button" :href="'/?lang=' + language">{{ t('registrationBackPortal') }}</a>
          </section>

          <section v-else-if="!config && busy" class="registration-state-card registration-loading" role="status" aria-live="polite">
            <span class="registration-spinner" aria-hidden="true"></span>
            <h2>{{ t('registrationLoading') }}</h2>
            <p>{{ t('registrationLoadingText') }}</p>
          </section>

          <section v-else-if="!config" class="registration-state-card" role="alert">
            <span class="registration-status-icon registration-status-unavailable" aria-hidden="true">!</span>
            <h2>{{ t('failedContent') }}</h2>
            <button type="button" class="button button-secondary registration-return-button" @click="load">{{ t('retry') }}</button>
          </section>

          <form v-else-if="config.habilitado" class="registration-form-card" :aria-busy="busy" @submit.prevent="submit">
            <div class="registration-form-intro">
              <span class="registration-section-eyebrow">{{ t('registrationFormEyebrow') }}</span>
              <h2>{{ t('registrationFormTitle') }}</h2>
              <p>{{ t('registrationInstructions') }}</p>
              <p class="registration-required-note"><span aria-hidden="true">*</span> {{ t('registrationRequiredHelp') }}</p>
            </div>

            <section class="registration-form-section" aria-labelledby="registration-code-title">
              <div class="registration-section-heading">
                <span class="registration-section-number" aria-hidden="true">01</span>
                <div>
                  <h3 id="registration-code-title">{{ t('registrationSectionCode') }}</h3>
                  <p>{{ t('registrationSectionCodeText') }}</p>
                </div>
              </div>
              <div class="registration-fields registration-fields-code">
                <label class="registration-field registration-field-full" for="registration-code">
                  <span class="registration-field-heading">{{ t('code') }} <span aria-hidden="true" class="registration-required">*</span></span>
                  <input id="registration-code" v-model.trim="fields.codigo" required minlength="6" maxlength="32"
                    autocomplete="off" :aria-invalid="notice === 'codeInvalid' ? 'true' : undefined"
                    :aria-describedby="notice === 'codeInvalid' ? 'registration-code-hint registration-code-error' : 'registration-code-hint'"
                    spellcheck="false">
                  <small v-if="notice === 'codeInvalid'" id="registration-code-error" class="registration-field-error" role="alert">{{ t('codeInvalid') }}</small>
                  <small id="registration-code-hint" class="registration-field-hint">{{ t('registrationCodeHint') }}</small>
                </label>
              </div>
            </section>

            <section class="registration-form-section" aria-labelledby="registration-personal-title">
              <div class="registration-section-heading">
                <span class="registration-section-number" aria-hidden="true">02</span>
                <div>
                  <h3 id="registration-personal-title">{{ t('registrationSectionIdentity') }}</h3>
                  <p>{{ t('registrationSectionIdentityText') }}</p>
                </div>
              </div>
              <div class="registration-fields">
                <label class="registration-field" for="registration-document-type">
                  <span class="registration-field-heading">{{ t('identityType') }} <span aria-hidden="true" class="registration-required">*</span></span>
                  <select id="registration-document-type" v-model="fields.tipo_documento_id" required>
                    <option value="" disabled>{{ t('choose') }}</option>
                    <option v-for="item in documents" :key="item.id" :value="item.id">{{ item.nombre }}</option>
                  </select>
                </label>
                <label class="registration-field" for="registration-document">
                  <span class="registration-field-heading">{{ t('identityNumber') }} <span aria-hidden="true" class="registration-required">*</span></span>
                  <input id="registration-document" v-model.trim="fields.documento" maxlength="80" required autocomplete="off">
                </label>
                <template v-for="[key, name, type] in inputs.filter(([key]) => !['telefono','correo'].includes(key))" :key="key">
                  <label class="registration-field" :for="'registration-' + key">
                    <span class="registration-field-heading">{{ t(name) }} <span aria-hidden="true" class="registration-required">*</span></span>
                    <input :id="'registration-' + key" v-model="fields[key]" :type="type"
                      :max="key === 'nacimiento' ? config.fecha_actual : undefined" maxlength="80" required
                      :autocomplete="key === 'nombres' ? 'given-name' : key === 'apellidos' ? 'family-name' : 'bday'"
                      :aria-invalid="key === 'nacimiento' && (futureBirthDate || minorUnavailable) ? 'true' : undefined"
                      :aria-describedby="key === 'nacimiento' && (futureBirthDate || minorUnavailable) ? 'registration-birth-error' : undefined">
                    <small v-if="key === 'nacimiento' && (futureBirthDate || minorUnavailable)" id="registration-birth-error"
                      class="registration-field-error" role="alert">{{ t(futureBirthDate ? 'invalidMemberDate' : 'minorRegistrationUnavailable') }}</small>
                  </label>
                </template>
                <label class="registration-field" for="registration-gender">
                  <span class="registration-field-heading">{{ t('gender') }} <span class="registration-optional">{{ t('registrationOptional') }}</span></span>
                  <select id="registration-gender" v-model="fields.genero">
                    <option value="F">{{ t('female') }}</option>
                    <option value="M">{{ t('male') }}</option>
                    <option value="NR">{{ t('noAnswer') }}</option>
                  </select>
                </label>
              </div>
            </section>

            <section class="registration-form-section" aria-labelledby="registration-contact-title">
              <div class="registration-section-heading">
                <span class="registration-section-number" aria-hidden="true">03</span>
                <div>
                  <h3 id="registration-contact-title">{{ t('registrationSectionContact') }}</h3>
                  <p>{{ t('registrationSectionContactText') }}</p>
                </div>
              </div>
              <div class="registration-fields">
                <label v-for="[key, name, type] in inputs.filter(([key]) => ['telefono','correo'].includes(key))"
                  :key="key" class="registration-field" :for="'registration-' + key">
                  <span class="registration-field-heading">{{ t(name) }} <span class="registration-optional">{{ t('registrationOptional') }}</span></span>
                  <input :id="'registration-' + key" v-model="fields[key]" :type="type"
                    :maxlength="key === 'correo' ? 254 : 80" :autocomplete="key === 'correo' ? 'email' : 'tel'">
                </label>
              </div>
              <fieldset v-if="ministries.length" class="registration-ministry-block">
                <legend>{{ t('ministries') }} <span class="registration-optional">{{ t('registrationOptional') }}</span></legend>
                <div class="registration-ministry-grid">
                  <label v-for="item in ministries" :key="item.id" class="registration-ministry-option">
                    <input v-model="fields.ministerio_ids" type="checkbox" :value="item.id">
                    <span>{{ item.nombre }}</span>
                  </label>
                </div>
              </fieldset>
            </section>

            <fieldset v-if="minor && config.menores_habilitados" class="registration-form-section registration-representative-section">
              <legend class="registration-fieldset-legend"><span class="registration-section-number" aria-hidden="true">+</span>
                {{ t('registrationSectionRepresentative') }}</legend>
              <p class="registration-representative-guide">{{ t('minorRepresentativeGuidance') }}</p>
              <p v-if="notice === 'needRepresentative'" class="registration-field-error" role="alert">{{ t('needRepresentative') }}</p>
              <div class="registration-fields">
                <label class="registration-field" for="registration-representative-name">
                  <span class="registration-field-heading">{{ t('catalogName') }} <span aria-hidden="true" class="registration-required">*</span></span>
                  <input id="registration-representative-name" v-model.trim="representative.nombre" maxlength="180" required autocomplete="name">
                </label>
                <label class="registration-field" for="registration-representative-relation">
                  <span class="registration-field-heading">{{ t('relation') }} <span aria-hidden="true" class="registration-required">*</span></span>
                  <select id="registration-representative-relation" v-model="representative.relacion" required>
                    <option value="" disabled>{{ t('choose') }}</option>
                    <option value="padre">{{ t('father') }}</option>
                    <option value="madre">{{ t('mother') }}</option>
                    <option value="tutor">{{ t('guardian') }}</option>
                    <option value="representante_legal">{{ t('legalRepresentative') }}</option>
                  </select>
                </label>
                <label class="registration-field" for="registration-representative-type">
                  <span class="registration-field-heading">{{ t('representativeType') }} <span aria-hidden="true" class="registration-required">*</span></span>
                  <select id="registration-representative-type" v-model="representative.tipo_documento_id" required>
                    <option value="" disabled>{{ t('choose') }}</option>
                    <option v-for="item in documents" :key="item.id" :value="item.id">{{ item.nombre }}</option>
                  </select>
                </label>
                <label class="registration-field" for="registration-representative-document">
                  <span class="registration-field-heading">{{ t('representativeNumber') }} <span aria-hidden="true" class="registration-required">*</span></span>
                  <input id="registration-representative-document" v-model.trim="representative.documento" maxlength="80" required autocomplete="off">
                </label>
                <label class="registration-field" for="registration-representative-phone">
                  <span class="registration-field-heading">{{ t('representativePhone') }} <span aria-hidden="true" class="registration-required">*</span></span>
                  <input id="registration-representative-phone" v-model.trim="representative.telefono" type="tel" maxlength="80" required autocomplete="tel">
                </label>
              </div>
            </fieldset>

            <section class="registration-form-section registration-security-section" aria-labelledby="registration-security-title">
              <div class="registration-section-heading">
                <span class="registration-section-number" aria-hidden="true">04</span>
                <div>
                  <h3 id="registration-security-title">{{ t('registrationSectionSecurity') }}</h3>
                  <p>{{ t('registrationSectionSecurityText') }}</p>
                </div>
              </div>
              <div class="registration-consent-box">
                <label for="registration-privacy">
                  <input id="registration-privacy" v-model="fields.acepta" type="checkbox" required
                    :aria-invalid="notice === 'currentPolicyRequired' ? 'true' : undefined"
                    :aria-describedby="notice === 'currentPolicyRequired' ? 'registration-privacy-error' : undefined">
                  <span>{{ t('acceptPrivacy') }}
                    <a class="registration-policy-link" :href="privacyUrl" target="_blank" rel="noopener noreferrer">
                      {{ t('privacy') }} {{ config.politica.version }} <span aria-hidden="true">↗</span>
                    </a>
                  </span>
                </label>
              </div>
              <p v-if="notice === 'currentPolicyRequired'" id="registration-privacy-error"
                class="registration-field-error registration-consent-error" role="alert">{{ t('currentPolicyRequired') }}</p>
              <div class="registration-security-verification">
                <div ref="container" class="registration-captcha" aria-label="Verificación de seguridad"></div>
                <button v-if="captchaError" class="button button-secondary registration-retry-captcha" type="button" @click="initCaptcha">{{ t('retryCaptcha') }}</button>
                <p v-if="!captcha" class="registration-captcha-hint" role="status">{{ t('completeCaptcha') }}</p>
                <p v-if="notice === 'captchaFailed'" class="registration-field-error" role="alert">{{ t('captchaFailed') }}</p>
              </div>
              <div class="registration-submit-area">
                <button class="button button-primary registration-submit-button" type="submit"
                  :disabled="busy || !captcha || futureBirthDate || minorUnavailable">
                  <span>{{ busy ? t('registrationLoading') : t('submitRegistration') }}</span><span aria-hidden="true">→</span>
                </button>
                <p class="registration-secure-caption"><span aria-hidden="true">♢</span> {{ t('registrationSecureCaption') }}</p>
              </div>
            </section>
          </form>
        </div>
      </div>
    </div>
  </main>
</template>
