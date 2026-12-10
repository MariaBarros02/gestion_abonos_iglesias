<script setup>
import { ref } from 'vue'

const props = defineProps({ modelValue: { type: String, default: null } })
const emit = defineEmits(['update:modelValue'])
const filename = ref('')
const error = ref('')
const input = ref(null)

async function change(event) {
  const file = event.target.files?.[0]
  if (!file) return
  if (!['image/png', 'image/jpeg', 'image/webp'].includes(file.type) || file.size > 1_000_000) {
    error.value = 'Usa PNG, JPEG o WebP de máximo 1 MB.'
    input.value.value = ''
    return
  }
  try {
    const data = await new Promise((resolve, reject) => {
      const reader = new FileReader()
      reader.onload = () => resolve(reader.result)
      reader.onerror = reject
      reader.readAsDataURL(file)
    })
    filename.value = file.name
    error.value = ''
    emit('update:modelValue', data)
  } catch { error.value = 'No se pudo leer la imagen.' }
}
</script>

<template>
  <span class="image-upload" :class="{ 'image-upload--filled': modelValue }">
    <span class="image-upload-preview" aria-hidden="true"><img v-if="modelValue" :src="modelValue" alt=""><span v-else>▧</span></span>
    <span class="image-upload-copy"><strong>{{ modelValue ? 'Cambiar imagen' : 'Seleccionar imagen' }}</strong>
      <small>{{ filename || 'PNG, JPEG o WebP · máximo 1 MB' }}</small></span>
    <input ref="input" type="file" accept="image/png,image/jpeg,image/webp" @change="change">
  </span>
  <small v-if="error" class="form-field-error" role="alert">{{ error }}</small>
</template>
