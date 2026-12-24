<script setup>
import { computed, onMounted, reactive, ref } from 'vue'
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
const sectionBusy = ref('')
const sectionNotices = reactive({ informacion: '', horarios: '', colores: '', logo: '' })
const saved = reactive({ informacion: '', horarios: '', colores: '' })
const catalogs = [['ministerios', 'ministries'], ['categorias', 'categories'], ['medios-pago', 'paymentMethods']]
const colorPattern = /^#[0-9a-fA-F]{6}$/
const themes = Object.freeze([
  { id: 'azul', label: 'Azul institucional', primary: '#24476B', secondary: '#6B9AC4', accent: '#DBEAFE' },
  { id: 'verde', label: 'Verde esperanza', primary: '#326B50', secondary: '#A3C9A8', accent: '#DCFCE7' },
  { id: 'violeta', label: 'Violeta espiritual', primary: '#63458A', secondary: '#B9A3D5', accent: '#EDE9FE' },
  { id: 'terracota', label: 'Terracota cálido', primary: '#A6533D', secondary: '#E6B89C', accent: '#FFEDD5' },
  { id: 'turquesa', label: 'Turquesa armonía', primary: '#237C80', secondary: '#92D1CC', accent: '#CCFBF1' },
])
function pickerColor(value, fallback) { return colorPattern.test(value) ? value : fallback }
function setColor(key, value) { details[key] = value.toUpperCase() }
const chosenTheme = computed(() => themes.find(theme =>
  theme.primary === (details.color_principal || '').toUpperCase() &&
  theme.secondary === (details.color_secundario || '').toUpperCase(),
)?.id || 'personalizado')
const accent = computed(() => themes.find(theme => theme.id === chosenTheme.value)?.accent || '#EFF6F3')
function contrastOn(hex) {
  const rgb = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map(v => v <= .04045 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4)
  const luminance = rgb[0] * .2126 + rgb[1] * .7152 + rgb[2] * .0722
  return (luminance + .05) / .071777 >= 4.5 ? '#1E293B' : luminance <= .1833 ? '#FFFFFF' : '#000000'
}
function selectTheme(theme) {
  details.color_principal = theme.primary
  details.color_secundario = theme.secondary
}
function payload(section) {
  if (section === 'informacion') return {
    nombre: details.nombre.trim(), direccion: details.direccion.trim() || null,
    correo: details.correo.trim() || null, telefono: details.telefono.trim() || null,
  }
  if (section === 'horarios') return { horarios: hours.value.split('\n').map(line => line.trim()).filter(Boolean) }
  return { color_principal: details.color_principal || null, color_secundario: details.color_secundario || null }
}
function isDirty(section) { return JSON.stringify(payload(section)) !== saved[section] }

async function load() {
  busy.value = true
  notice.value = ''
  try {
    const response = await fetch('/api/v1/public/iglesia')
    if (!response.ok) throw new Error()
    const data = await response.json()
    if (data) {
      for (const field of Object.keys(details)) details[field] = data[field] || ''
      hours.value = (data.horarios || []).join('\n')
      uploadedLogo.value = Boolean(data.logo_url)
      for (const section of ['informacion', 'horarios', 'colores'])
        saved[section] = JSON.stringify(payload(section))
    }
    loaded.value = true
  } catch { notice.value = 'failedContent' }
  finally { busy.value = false }
}

async function send(path, body, method = 'PUT') {
  const response = await fetch('/api/v1/admin/institucion' + path, {
    method,
    headers: { 'Content-Type': 'application/json', 'X-Abonos-Request': '1' },
    body: JSON.stringify(body),
  })
  if (response.status === 401 || response.status === 403) emit('session-ended')
  if (response.status === 422) throw new Error(path === '/logo' ? 'invalidLogo' : 'invalidInstitution')
  if (response.status === 409) throw new Error('saveInstitutionFirst')
  if (!response.ok) throw new Error('sessionFailed')
}

async function saveSection(section) {
  if (busy.value || sectionBusy.value || !isDirty(section)) return
  sectionBusy.value = section
  sectionNotices[section] = ''
  const current = payload(section)
  try {
    await send('/' + section, current, 'PATCH')
    saved[section] = JSON.stringify(current)
    sectionNotices[section] = 'saved'
    emit('institution-changed')
  } catch (error) {
    sectionNotices[section] = ['invalidInstitution', 'saveInstitutionFirst'].includes(error.message)
      ? error.message : 'sessionFailed'
  } finally { sectionBusy.value = '' }
}

async function saveLogo(remove = false) {
  if (busy.value || sectionBusy.value) return
  sectionBusy.value = 'logo'
  sectionNotices.logo = ''
  try {
    const file = logo.value
    if (!remove && (!file || file.size > 2_000_000 || !['image/png', 'image/jpeg', 'image/webp'].includes(file.type)))
      throw new Error('invalidLogo')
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
    if (logoInput.value) logoInput.value.value = ''
    logo.value = null
    sectionNotices.logo = 'saved'
    emit('institution-changed')
  } catch (error) {
    sectionNotices.logo = ['invalidLogo', 'saveInstitutionFirst'].includes(error.message)
      ? error.message : 'sessionFailed'
  } finally { sectionBusy.value = '' }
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
      <div class="institution-settings-form">
        <form class="institution-settings-card" aria-labelledby="institution-general-heading" @submit.prevent="saveSection('informacion')">
          <div class="institution-settings-card-header">
            <span class="institution-settings-card-icon" aria-hidden="true">⌂</span>
            <div><span class="institution-settings-step">{{ t('uiProfileStep') }}</span>
              <h4 id="institution-general-heading">{{ t('uiProfileTitle') }}</h4>
              <p>{{ t('uiProfileLead') }}</p></div>
          </div>
          <div class="institution-settings-fields">
            <label class="institution-settings-field institution-settings-field--wide"><span class="institution-required-label">{{ t('institutionName') }} <span class="required-indicator" aria-hidden="true">*</span></span>
              <input v-model.trim="details.nombre" required maxlength="160" autocomplete="organization" :placeholder="t('uiNamePlaceholder')"></label>
            <label class="institution-settings-field institution-settings-field--wide">{{ t('address') }}
              <input v-model.trim="details.direccion" maxlength="254" autocomplete="street-address" :placeholder="t('uiAddressPlaceholder')"></label>
            <label class="institution-settings-field">{{ t('email') }}
              <input v-model.trim="details.correo" type="email" maxlength="254" autocomplete="email" placeholder="contacto@ejemplo.org"></label>
            <label class="institution-settings-field">{{ t('phone') }}
              <input v-model.trim="details.telefono" type="tel" maxlength="254" autocomplete="tel" :placeholder="t('uiPhonePlaceholder')"></label>
          </div>
          <div class="institution-settings-section-actions">
            <ActionNotice v-if="sectionNotices.informacion" :code="sectionNotices.informacion">{{ t(sectionNotices.informacion) }}</ActionNotice>
            <button type="submit" class="button button-primary" :disabled="busy || !!sectionBusy || !isDirty('informacion')">{{ sectionBusy === 'informacion' ? t('loading') : t('uiSaveInstitutionInformation') }}</button>
          </div>
        </form>

        <form class="institution-settings-card" aria-labelledby="institution-schedule-heading" @submit.prevent="saveSection('horarios')">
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
          <div class="institution-settings-section-actions">
            <ActionNotice v-if="sectionNotices.horarios" :code="sectionNotices.horarios">{{ t(sectionNotices.horarios) }}</ActionNotice>
            <button type="submit" class="button button-primary" :disabled="busy || !!sectionBusy || !isDirty('horarios')">{{ sectionBusy === 'horarios' ? t('loading') : t('uiSaveInstitutionHours') }}</button>
          </div>
        </form>

        <form class="institution-settings-card" aria-labelledby="institution-appearance-heading" @submit.prevent="saveSection('colores')">
          <div class="institution-settings-card-header">
            <span class="institution-settings-card-icon" aria-hidden="true">◈</span>
            <div><span class="institution-settings-step">{{ t('uiAppearanceStep') }}</span>
              <h4 id="institution-appearance-heading">{{ t('uiAppearanceTitle') }}</h4>
              <p>{{ t('uiAppearanceLead') }}</p></div>
          </div>
          <div class="institution-theme-intro">
            <strong>{{ t('uiPresetThemesTitle') }}</strong>
            <span>{{ t('uiPresetThemesHelp') }}</span>
          </div>
          <div class="institution-theme-grid" role="group" :aria-label="t('uiPresetThemesTitle')">
            <button v-for="theme in themes" :key="theme.id" type="button" class="institution-theme-card"
              :class="{ 'institution-theme-card--selected': chosenTheme === theme.id }"
              :aria-pressed="chosenTheme === theme.id"
              :disabled="busy || !!sectionBusy" @click="selectTheme(theme)">
              <span class="institution-theme-sample" :style="{ background: theme.accent }" aria-hidden="true">
                <span class="institution-theme-sample-header" :style="{ background: theme.primary }"></span>
                <span class="institution-theme-sample-body">
                  <span class="institution-theme-sample-line" :style="{ background: theme.primary }"></span>
                  <span class="institution-theme-sample-button" :style="{ background: theme.secondary }"></span>
                </span>
              </span>
              <span class="institution-theme-card-footer">
                <strong>{{ t('uiTheme' + theme.id[0].toUpperCase() + theme.id.slice(1)) }}</strong>
                <span class="institution-theme-selected-mark" aria-hidden="true">{{ chosenTheme === theme.id ? '✓' : '○' }}</span>
              </span>
            </button>
          </div>
          <p class="institution-theme-current" role="status">{{ t('uiSelectedTheme') }}:
            <strong>{{ chosenTheme === 'personalizado' ? t('uiCustomTheme') : t('uiTheme' + chosenTheme[0].toUpperCase() + chosenTheme.slice(1)) }}</strong>
          </p>
          <div class="institution-settings-colors">
            <div class="institution-color-field">
              <label for="institution-primary-color">{{ t('primaryColor') }}</label>
              <div class="institution-color-control">
                <input type="color" :value="pickerColor(details.color_principal, '#24476B')"
                  :aria-label="`${t('pickColor')} · ${t('primaryColor')}`"
                  @input="setColor('color_principal', $event.target.value)">
                <input id="institution-primary-color" v-model.trim="details.color_principal"
                  placeholder="#143B47" maxlength="7" pattern="#[a-fA-F0-9]{6}" autocomplete="off">
              </div>
            </div>
            <div class="institution-color-field">
              <label for="institution-secondary-color">{{ t('secondaryColor') }}</label>
              <div class="institution-color-control">
                <input type="color" :value="pickerColor(details.color_secundario, '#6B9AC4')"
                  :aria-label="`${t('pickColor')} · ${t('secondaryColor')}`"
                  @input="setColor('color_secundario', $event.target.value)">
                <input id="institution-secondary-color" v-model.trim="details.color_secundario"
                  placeholder="#08776D" maxlength="7" pattern="#[a-fA-F0-9]{6}" autocomplete="off">
              </div>
            </div>
          </div>
          <div class="institution-settings-preview institution-theme-live-preview" aria-label="Vista previa del tema seleccionado">
            <div class="institution-theme-live-header" :style="{ background: pickerColor(details.color_principal, '#24476B'), color: contrastOn(pickerColor(details.color_principal, '#24476B')) }">
              <span>✦ {{ t('uiPreviewTitle') }}</span><small>{{ t('uiPreviewHeader') }}</small>
            </div>
            <div class="institution-theme-live-content" :style="{ background: accent }">
              <span>{{ t('uiPreviewContent') }}</span>
              <span class="institution-theme-live-button" :style="{ background: pickerColor(details.color_secundario, '#6B9AC4'), color: contrastOn(pickerColor(details.color_secundario, '#6B9AC4')) }">{{ t('uiPreviewButton') }}</span>
            </div>
          </div>
          <div class="institution-settings-section-actions">
            <ActionNotice v-if="sectionNotices.colores" :code="sectionNotices.colores">{{ t(sectionNotices.colores) }}</ActionNotice>
            <button type="submit" class="button button-primary" :disabled="busy || !!sectionBusy || !isDirty('colores')">{{ sectionBusy === 'colores' ? t('loading') : t('uiSaveInstitutionColors') }}</button>
          </div>
        </form>

      </div>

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
            <button class="button button-primary" type="submit" :disabled="busy || !!sectionBusy || !logo">{{ sectionBusy === 'logo' ? t('loading') : t('saveLogo') }}</button>
            <button v-if="uploadedLogo" class="button button-secondary" type="button"
              :disabled="busy || !!sectionBusy" @click="saveLogo(true)">{{ t('removeLogo') }}</button>
            <ActionNotice v-if="sectionNotices.logo" :code="sectionNotices.logo">{{ t(sectionNotices.logo) }}</ActionNotice>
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
