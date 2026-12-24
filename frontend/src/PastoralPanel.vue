<script setup>
import { ref, watch } from 'vue'

import AccountManagement from './AccountManagement.vue'
import AuditPanel from './AuditPanel.vue'
import EventsPanel from './EventsPanel.vue'
import CodesPanel from './CodesPanel.vue'
import InstitutionSettings from './InstitutionSettings.vue'
import { t } from './i18n.js'
import ActionNotice from './ActionNotice.vue'

const props = defineProps({ dateTime: { type: Intl.DateTimeFormat, required: true }, accountId: { type: Number, required: true }, activeTab: { type: String, required: true } })
const emit = defineEmits(['session-ended', 'institution-changed'])

const section = ref('eventos')
const items = ref([])
const next = ref(0)
const loading = ref(false)
const error = ref('')
const draftVersion = ref('')
const draftText = ref('')
const policyNotice = ref('')
const publishing = ref(false)
let selectionVersion = 0
const states = {
  borrador: 'draft', activo: 'active', finalizado: 'finished',
  cerrado: 'closed', cancelado: 'cancelled', archivado: 'archived',
}
async function load(version = selectionVersion) {
  loading.value = true
  error.value = ''
  try {
    const path = section.value === 'politicas-privacidad'
      ? section.value : `publicaciones/${section.value}`
    const response = await fetch(`/api/v1/admin/${path}?offset=${next.value}`)
    if (response.status === 401 || response.status === 403) emit('session-ended')
    if (!response.ok) throw new Error('admin')
    const page = await response.json()
    if (version !== selectionVersion) return
    const existing = new Set(items.value.map((item) => item.id))
    items.value.push(...page.items.filter((item) => !existing.has(item.id)))
    next.value = page.siguiente_offset
  } catch {
    if (version === selectionVersion) error.value = 'failedContent'
  } finally {
    if (version === selectionVersion) loading.value = false
  }
}

async function selectSection(selected) {
  const version = ++selectionVersion
  section.value = selected
  items.value = []
  next.value = 0
  if (['usuarios', 'institucion', 'codigos', 'auditoria', 'eventos'].includes(selected)) loading.value = false
  else await load(version)
}

async function save(item) {
  item.saving = true
  item.notice = ''
  try {
    const response = await fetch(`/api/v1/admin/publicaciones/${section.value}/${item.id}`, {
      method: 'PATCH',
      headers: { 'X-Abonos-Request': '1', 'Content-Type': 'application/json' },
      body: JSON.stringify({ publico: item.publico, publicado: item.publicado }),
    })
    if (response.status === 401 || response.status === 403) emit('session-ended')
    if (response.status === 409) item.notice = 'invalidPublication'
    else if (!response.ok) throw new Error('publication')
    else item.notice = 'saved'
  } catch {
    item.notice = 'sessionFailed'
  } finally {
    item.saving = false
  }
}

async function publishPolicy() {
  publishing.value = true
  policyNotice.value = ''
  try {
    const response = await fetch('/api/v1/admin/politicas-privacidad', {
      method: 'POST',
      headers: { 'X-Abonos-Request': '1', 'Content-Type': 'application/json' },
      body: JSON.stringify({ version: draftVersion.value, contenido: draftText.value }),
    })
    if (response.status === 401 || response.status === 403) emit('session-ended')
    if (response.status === 409) policyNotice.value = 'duplicateVersion'
    else if (!response.ok) throw new Error('policy')
    else {
      draftVersion.value = ''
      draftText.value = ''
      policyNotice.value = 'saved'
      await selectSection('politicas-privacidad')
    }
  } catch {
    policyNotice.value = 'sessionFailed'
  } finally {
    publishing.value = false
  }
}

watch(() => props.activeTab, (tab) => { void selectSection(tab) }, { immediate: true })
</script>

<template>
  <section class="listing space-y-4" :aria-busy="loading">
    <h2 v-if="!['eventos', 'usuarios', 'institucion', 'codigos', 'politicas-privacidad', 'auditoria'].includes(section)">{{ t(section === 'auditoria' ? 'audit' : section === 'politicas-privacidad' ? 'privacy' : section === 'usuarios' ? 'users' : section === 'institucion' ? 'institution' : section === 'codigos' ? 'codes' : 'publications') }}</h2>
    <p v-if="loading" role="status">{{ t('loading') }}</p>
    <ActionNotice v-else-if="error" :code="error">{{ t(error) }}</ActionNotice>
    <p v-else-if="!['usuarios', 'institucion', 'codigos', 'auditoria', 'eventos', 'politicas-privacidad'].includes(section) && !items.length" class="admin-empty-state">{{ t('noAdminItems') }}</p>

    <AccountManagement v-if="section === 'usuarios'" :account-id="accountId" @session-ended="emit('session-ended')" />
    <InstitutionSettings v-else-if="section === 'institucion'" @session-ended="emit('session-ended')"
      @institution-changed="emit('institution-changed')" />
    <CodesPanel v-else-if="section === 'codigos'" :date-time="dateTime" @session-ended="emit('session-ended')" />
    <AuditPanel v-else-if="section === 'auditoria'" :date-time="dateTime" @session-ended="emit('session-ended')" />
    <EventsPanel v-else-if="section === 'eventos'" @session-ended="emit('session-ended')" />

    <template v-else-if="section === 'politicas-privacidad'">
      <header class="admin-info-banner" aria-labelledby="privacy-banner-heading">
        <span class="admin-info-banner-icon" aria-hidden="true">♧</span>
        <div><h2 id="privacy-banner-heading">{{ t('privacy') }}</h2><p>{{ t('uiPrivacyBannerLead') }}</p></div>
      </header>
      <form class="info-panel access-card space-y-3" @submit.prevent="publishPolicy">
        <label for="policy-version">{{ t('policyVersion') }}</label>
        <input id="policy-version" v-model="draftVersion" required maxlength="80">
        <label for="policy-text">{{ t('policyText') }}</label>
        <textarea id="policy-text" v-model="draftText" required maxlength="50000" rows="6"></textarea>
        <button class="button button-primary" type="submit" :disabled="publishing">{{ t('publishPolicy') }}</button>
        <ActionNotice v-if="policyNotice" :code="policyNotice">{{ t(policyNotice) }}</ActionNotice>
      </form>
      <ul class="space-y-3">
        <li v-for="item in items" :key="item.id" class="listing-card">
          <details>
            <summary>{{ t('policyVersion') }} {{ item.version }} · {{ dateTime.format(new Date(item.publicada)) }}</summary>
            <p class="mt-3 whitespace-pre-wrap">{{ item.contenido }}</p>
          </details>
        </li>
      </ul>
    </template>

    <ul v-else class="space-y-3">
      <li v-for="item in items" :key="item.id" class="listing-card">
        <form class="space-y-3" @submit.prevent="save(item)">
          <h3>{{ item.nombre }}</h3>
          <p>{{ t('recordState') }} · {{ t(states[item.estado]) ?? item.estado }}</p>
          <fieldset class="flex flex-wrap items-center gap-4" :disabled="item.saving">
            <label class="flex items-center gap-2">
              <input v-model="item.publico" type="checkbox" @change="item.publicado = item.publico && item.publicado">
              {{ t('publicLabel') }}
            </label>
            <label class="flex items-center gap-2">
              <input v-model="item.publicado" type="checkbox" :disabled="!item.publico || item.estado !== 'activo'">
              {{ t('publishedLabel') }}
            </label>
            <button type="submit" class="button button-primary">{{ t('save') }}</button>
          </fieldset>
          <ActionNotice v-if="item.notice" :code="item.notice">{{ t(item.notice) }}</ActionNotice>
        </form>
      </li>
    </ul>

    <button v-if="!['usuarios', 'institucion', 'codigos', 'auditoria', 'eventos'].includes(section) && (error || (items.length && next !== null))" type="button"
      class="text-button" :disabled="loading" @click="load">{{ t(error ? 'retry' : 'more') }}</button>
  </section>
</template>

<style scoped>
dt { font-weight: 650; }
[aria-pressed="true"] { text-decoration-thickness: 3px; }
</style>
