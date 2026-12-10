<script setup>
const props = defineProps({ modelValue: { type: Array, required: true }, options: { type: Array, required: true }, emptyText: { type: String, default: '' } })
const emit = defineEmits(['update:modelValue'])
function toggle(value) {
  const current = [...new Set(props.modelValue)]
  emit('update:modelValue', current.includes(value) ? current.filter(item => item !== value) : [...current, value])
}
</script>

<template>
  <span class="multi-choice" role="group" :aria-label="`${modelValue.length} seleccionados`">
    <span v-if="!options.length" class="multi-choice-empty">{{ emptyText || 'No hay opciones disponibles.' }}</span>
    <label v-for="option in options" :key="option.value" class="multi-choice-option" :class="{ 'multi-choice-option--selected': modelValue.includes(option.value) }">
      <input type="checkbox" :checked="modelValue.includes(option.value)" @change="toggle(option.value)">
      <span>{{ option.label }}</span>
    </label>
  </span>
</template>
