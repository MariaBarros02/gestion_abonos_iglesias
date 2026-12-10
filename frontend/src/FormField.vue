<script setup>
defineProps({ label: { type: String, required: true }, required: Boolean, group: Boolean, hint: { type: String, default: '' } })
</script>

<template>
  <component :is="group ? 'div' : 'label'" class="form-field" :role="group ? 'group' : undefined" :aria-label="group ? label : undefined">
    <span class="form-field-heading"><span>{{ label }}</span><small>{{ required ? 'Obligatorio' : 'Opcional' }}</small></span>
    <slot />
    <small v-if="hint" class="form-field-hint">{{ hint }}</small>
  </component>
</template>
