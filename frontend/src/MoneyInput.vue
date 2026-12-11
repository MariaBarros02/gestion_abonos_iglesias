<script setup>
import { ref, watch } from 'vue'
import { formatMoney, parseMoney } from './money.js'

const props = defineProps({ modelValue: { type: [String, Number], default: '' }, required: Boolean, allowZero: Boolean, disabled: Boolean })
const emit = defineEmits(['update:modelValue'])
const display = ref(formatMoney(props.modelValue))
const input = ref(null)
const focused = ref(false)
watch(() => props.modelValue, value => {
  if (!focused.value) display.value = formatMoney(value)
})

function update(event) {
  display.value = event.target.value
  const parsed = parseMoney(display.value, props.allowZero)
  input.value.setCustomValidity(parsed === null ? 'Ingresa un importe mayor que cero, por ejemplo 1.000,00.' : '')
  emit('update:modelValue', parsed === null ? '' : parsed)
}
function blur() {
  focused.value = false
  const parsed = parseMoney(display.value, props.allowZero)
  if (parsed !== null) display.value = formatMoney(parsed)
}
</script>

<template>
  <span class="money-control">
    <span class="money-control-prefix" aria-hidden="true">$</span>
    <input ref="input" type="text" inputmode="decimal" autocomplete="off" placeholder="1.000,00"
      :value="display" :required="required" :disabled="disabled" :aria-invalid="parseMoney(display, allowZero) === null"
      @focus="focused = true" @input="update" @blur="blur">
    <span class="money-control-suffix" aria-hidden="true">COP</span>
  </span>
</template>
