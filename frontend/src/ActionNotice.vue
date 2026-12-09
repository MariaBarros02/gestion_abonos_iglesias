<script setup>
import { computed, onUnmounted, ref, watch } from 'vue'

const props = defineProps({ code: { type: String, required: true } })
const success = new Set([
  'saved', 'inviteAccepted', 'pastoralLinkSent', 'pastoralDisabled', 'passwordSaved',
  'registrationSubmitted', 'policyPublished',
])
const warning = new Set([
  'minorRegistrationSubmitted', 'resetAccepted', 'currentPolicyRequired',
  'invalidPublication', 'authorizationGate',
])
const tone = computed(() => success.has(props.code) ? 'success' : warning.has(props.code) ? 'warning' : 'error')
const visible = ref(true)
let timer
watch(() => props.code, () => {
  clearTimeout(timer)
  visible.value = true
  timer = setTimeout(() => { visible.value = false }, 3000)
}, { immediate: true })
onUnmounted(() => clearTimeout(timer))
</script>

<template>
  <div v-if="visible" class="action-notice" :class="`action-notice--${tone}`" :role="tone === 'error' ? 'alert' : 'status'">
    <span class="action-notice-icon" aria-hidden="true">{{ tone === 'success' ? '✓' : tone === 'warning' ? '!' : '×' }}</span>
    <span><slot /></span>
  </div>
</template>
