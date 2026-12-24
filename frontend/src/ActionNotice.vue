<script setup>
import { computed, onUnmounted, ref, watch } from 'vue'

const props = defineProps({
  code: { type: String, required: true },
  inline: Boolean,
  severity: { type: String, default: '' },
  dismissible: Boolean,
})
const emit = defineEmits(['dismiss'])
const success = new Set([
  'saved', 'inviteAccepted', 'pastoralLinkSent', 'pastoralDisabled', 'passwordSaved',
  'registrationSubmitted', 'policyPublished', 'copied',
])
const warning = new Set([
  'minorRegistrationSubmitted', 'resetAccepted', 'currentPolicyRequired',
  'invalidPublication', 'authorizationGate', 'minorRegistrationUnavailable',
])
const tone = computed(() => {
  if (['success', 'warning', 'error', 'info'].includes(props.severity)) return props.severity
  return success.has(props.code) ? 'success' : warning.has(props.code) ? 'warning' : 'error'
})
const visible = ref(true)
let timer
watch(() => props.code, () => {
  clearTimeout(timer)
  visible.value = true
  timer = setTimeout(() => { visible.value = false }, 3000)
}, { immediate: true })
function dismiss() {
  visible.value = false
  clearTimeout(timer)
  emit('dismiss')
}
onUnmounted(() => clearTimeout(timer))
</script>

<template>
  <Teleport to="#notice-layer" :disabled="inline">
    <div v-if="visible" class="action-notice" :class="[`action-notice--${tone}`, { 'action-notice--inline': inline }]" :role="tone === 'error' ? 'alert' : 'status'">
      <span class="action-notice-icon" aria-hidden="true">{{ tone === 'success' ? '✓' : tone === 'warning' ? '!' : '×' }}</span>
      <span class="action-notice-text"><slot /></span>
      <button v-if="dismissible" class="action-notice-close" type="button" aria-label="Cerrar mensaje" @click="dismiss">×</button>
    </div>
  </Teleport>
</template>
