<script setup>
import { onMounted, reactive, ref } from 'vue'

import CatalogManager from './CatalogManager.vue'
import { t } from './i18n.js'
import ActionNotice from './ActionNotice.vue'

const emit = defineEmits(['session-ended', 'institution-changed'])
const details = reactive({ nombre: '', direccion: '', correo: '', telefono: '', color_principal: '', color_secundario: '' })
const hours = ref('')
const logo = ref(null)
const logoInput = ref(null)
const uploadedLogo = ref(false)
const busy = ref(false)
const loaded = ref(false)
const notice = ref('')
const catalogs = [
  ['ministerios', 'ministries'], ['categorias', 'categories'], ['medios-pago', 'paymentMethods'],
]
const colorPattern = /^#[0-9a-fA-F]{6}$/
function pickerColor(value, fallback) { return colorPattern.test(value) ? value : fallback }
function setColor(key, value) { details[key] = value.toUpperCase() }

async function load() {
  busy.value = true
  notice.value = ''
  try {
    const response = await fetch('/api/v1/public/iglesia')
    if (!response.ok) throw new Error()
    const data = await response.json()
    if (data) {
      for (const field of Object.keys(details)) details[field] = data[field] || ''
      hours.value = data.horarios.join('\n')
      uploadedLogo.value = Boolean(data.logo_url)
    }
    loaded.value = true
  } catch {
    notice.value = 'failedContent'
  } finally {
    busy.value = false
  }
}

async function send(path, body) {
  const response = await fetch('/api/v1/admin/institucion' + path, {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json', 'X-Abonos-Request': '1' },
    body: JSON.stringify(body),
  })
  if (response.status === 401 || response.status === 403) emit('session-ended')
  if (response.status === 422) throw new Error(path ? 'invalidLogo' : 'invalidInstitution')
  if (response.status === 409) throw new Error('saveInstitutionFirst')
  if (!response.ok) throw new Error('sessionFailed')
}

async function run(operation) {
  busy.value = true
  notice.value = ''
  try {
    await operation()
    notice.value = 'saved'
    emit('institution-changed')
  } catch (error) {
    notice.value = ['invalidLogo', 'invalidInstitution', 'saveInstitutionFirst'].includes(error.message) ? error.message : 'sessionFailed'
  } finally {
    busy.value = false
  }
}

function save() {
  const optional = Object.fromEntries(Object.entries(details).map(([name, value]) => [name, value || null]))
  return run(() => send('', { ...optional, horarios: hours.value.split('\n').map((line) => line.trim()).filter(Boolean) }))
}

function saveLogo(remove = false) {
  return run(async () => {
    const file = logo.value
    if (!remove && (!file || file.size > 2_000_000 || !['image/png', 'image/jpeg', 'image/webp'].includes(file.type))) throw new Error('invalidLogo')
    let datos = null
    if (!remove) {
      datos = await new Promise((resolve, reject) => {
        const reader = new FileReader()
        reader.onload = () => resolve(reader.result.split(',')[1])
        reader.onerror = reject
        reader.readAsDataURL(file)
      })
    }
    await send('/logo', { datos })
    uploadedLogo.value = !remove
    logoInput.value.value = ''
    logo.value = null
  })
}

onMounted(load)
</script>

<template>
  <div class="institution-settings space-y-4" :aria-busy="busy">
    <div class="institution-settings-hero">
      <div class="institution-settings-symbol" aria-hidden="true">✦</div>
      <div>
        <span class="institution-settings-eyebrow">{{ t('uiInstitutionEyebrow') }}</span>
        <h3>{{ t('uiInstitutionTitle') }}</h3>
        <p>{{ t('uiInstitutionLead') }}</p>
      </div>
    </div>
    <ActionNotice v-if="notice" :code="notice">{{ t(notice) }}</ActionNotice>
    <button v-if="!loaded && !busy" class="button button-secondary" type="button" @click="load">{{ t('retry') }}</button>
    <template v-if="loaded">
      <form class="institution-settings-form" @submit.prevent="save">
        <section class="institution-settings-card" aria-labelledby="institution-general-heading">
          <div class="institution-settings-card-header">
            <span class="institution-settings-card-icon" aria-hidden="true">⌂</span>
            <div><span class="institution-settings-step">{{ t('uiProfileStep') }}</span>
              <h4 id="institution-general-heading">{{ t('uiProfileTitle') }}</h4>
              <p>{{ t('uiProfileLead') }}</p></div>
          </div>
          <div class="institution-settings-fields">
            <label class="institution-settings-field institution-settings-field--wide">{{ t('institutionName') }} <span aria-hidden="true">*</span>
              <input v-model.trim="details.nombre" required maxlength="160" autocomplete="organization" :placeholder="t('uiNamePlaceholder')"></label>
            <label class="institution-settings-field institution-settings-field--wide">{{ t('address') }}
              <input v-model.trim="details.direccion" maxlength="254" autocomplete="street-address" :placeholder="t('uiAddressPlaceholder')"></label>
            <label class="institution-settings-field">{{ t('email') }}
              <input v-model.trim="details.correo" type="email" maxlength="254" autocomplete="email" placeholder="contacto@ejemplo.org"></label>
            <label class="institution-settings-field">{{ t('phone') }}
              <input v-model.trim="details.telefono" type="tel" maxlength="254" autocomplete="tel" :placeholder="t('uiPhonePlaceholder')"></label>
          </div>
        </section>

        <section class="institution-settings-card" aria-labelledby="institution-schedule-heading">
          <div class="institution-settings-card-header">
            <span class="institution-settings-card-icon" aria-hidden="true">◷</span>
            <div><span class="institution-settings-step">{{ t('uiHoursStep') }}</span>
              <h4 id="institution-schedule-heading">{{ t('uiHoursTitle') }}</h4>
              <p>{{ t('uiHoursLead') }}</p></div>
          </div>
          <label class="institution-settings-field">{{ t('oneSchedulePerLine') }}
            <textarea v-model="hours" rows="4" maxlength="4020" :placeholder="t('uiHoursExample')"></textarea>
          </label>
          <p class="institution-settings-help">{{ t('uiHoursHelp') }}</p>
        </section>

        <section class="institution-settings-card" aria-labelledby="institution-appearance-heading">
          <div class="institution-settings-card-header">
            <span class="institution-settings-card-icon" aria-hidden="true">◈</span>
            <div><span class="institution-settings-step">{{ t('uiAppearanceStep') }}</span>
              <h4 id="institution-appearance-heading">{{ t('uiAppearanceTitle') }}</h4>
              <p>{{ t('uiAppearanceLead') }}</p></div>
          </div>
          <div class="institution-settings-colors">
            <div class="institution-color-field">
              <label for="institution-primary-color">{{ t('primaryColor') }}</label>
              <div class="institution-color-control">
                <input type="color" :value="pickerColor(details.color_principal, '#143B47')"
                  :aria-label="`${t('pickColor')} · ${t('primaryColor')}`"
                  @input="setColor('color_principal', $event.target.value)">
                <input id="institution-primary-color" v-model.trim="details.color_principal"
                  placeholder="#143B47" maxlength="7" pattern="#[a-fA-F0-9]{6}" autocomplete="off">
              </div>
            </div>
            <div class="institution-color-field">
              <label for="institution-secondary-color">{{ t('secondaryColor') }}</label>
              <div class="institution-color-control">
                <input type="color" :value="pickerColor(details.color_secundario, '#08776D')"
                  :aria-label="`${t('pickColor')} · ${t('secondaryColor')}`"
                  @input="setColor('color_secundario', $event.target.value)">
                <input id="institution-secondary-color" v-model.trim="details.color_secundario"
                  placeholder="#08776D" maxlength="7" pattern="#[a-fA-F0-9]{6}" autocomplete="off">
              </div>
            </div>
          </div>
          <div class="institution-settings-preview" aria-hidden="true">
            <span :style="{ background: pickerColor(details.color_principal, '#143B47') }"></span>
            <span :style="{ background: pickerColor(details.color_secundario, '#08776D') }"></span>
            <small>{{ t('uiColorsPreview') }}</small>
          </div>
        </section>

        <div class="institution-settings-save">
          <div><strong>{{ t('uiSaveInfo') }}</strong>
            <p>{{ t('uiSaveLead') }}</p></div>
          <button class="button button-primary" type="submit" :disabled="busy">{{ busy ? t('loading') : t('save') }}</button>
        </div>
      </form>

      <section class="institution-settings-card institution-settings-logo-section" aria-labelledby="institution-logo-heading">
        <div class="institution-settings-card-header">
          <span class="institution-settings-card-icon" aria-hidden="true">▧</span>
          <div><span class="institution-settings-step">{{ t('uiBrandStep') }}</span>
            <h4 id="institution-logo-heading">{{ t('institutionLogo') }}</h4>
            <p>{{ t('uiBrandLead') }}</p></div>
        </div>
        <form class="institution-settings-logo-form" @submit.prevent="saveLogo()">
          <label class="institution-logo-picker">
            <span class="institution-logo-dropzone">
              <span class="institution-logo-icon" aria-hidden="true">＋</span>
              <span><strong>{{ t('chooseLogo') }}</strong>
                <small>{{ logo ? `${logo.name} · ${(logo.size / 1000).toFixed(0)} kB` : t('logoFormats') }}</small></span>
            </span>
            <input ref="logoInput" type="file" accept="image/png,image/jpeg,image/webp"
              :aria-label="t('institutionLogo')" @change="logo = $event.target.files[0] || null">
          </label>
          <div class="institution-settings-logo-actions">
            <button class="button button-primary" type="submit" :disabled="busy || !logo">{{ t('saveLogo') }}</button>
            <button v-if="uploadedLogo" class="button button-secondary" type="button"
              :disabled="busy" @click="saveLogo(true)">{{ t('removeLogo') }}</button>
          </div>
        </form>
      </section>
    </template>
    <section class="institution-settings-catalogs" aria-label="Catálogos institucionales">
      <div class="institution-settings-catalogs-title">
        <h3>{{ t('uiCatalogsTitle') }}</h3>
        <p>{{ t('uiCatalogsLead') }}</p>
      </div>
      <CatalogManager v-for="[type, title] in catalogs" :key="type" :type="type" :title="title"
        @session-ended="emit('session-ended')" />
    </section>
  </div>
</template>
