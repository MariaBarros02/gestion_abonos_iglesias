<script setup>
import { computed } from 'vue'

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
</script>

<template>
  <div class="action-notice" :class="`action-notice--${tone}`" :role="tone === 'error' ? 'alert' : 'status'">
    <span class="action-notice-icon" aria-hidden="true">{{ tone === 'success' ? '✓' : tone === 'warning' ? '!' : '×' }}</span>
    <span><slot /></span>
  </div>
</template>
