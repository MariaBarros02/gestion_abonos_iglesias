<script setup>
import { computed, onUnmounted, ref, watch } from 'vue'

const props = defineProps({
  modelValue: { type: Array, required: true },
  label: { type: String, required: true },
  initialOptions: { type: Array, default: () => [] },
  id: { type: String, required: true },
})
const emit = defineEmits(['update:modelValue', 'found', 'session-ended'])
const search = ref('')
const matches = ref([])
const names = ref({})
const loading = ref(false)
const failure = ref(false)
let timer
let requestNumber = 0
const selected = computed(() => props.modelValue.map(id => ({ id, label: names.value[id] ||
  props.initialOptions.find(item => item.id === id)?.label || `Integrante #${id}` })))

watch(() => props.initialOptions, options => {
  names.value = { ...names.value, ...Object.fromEntries(options.map(item => [item.id, item.label])) }
}, { immediate: true })

function toggle(id) {
  emit('update:modelValue', props.modelValue.includes(id)
    ? props.modelValue.filter(value => value !== id) : [...props.modelValue, id])
}

function lookup() {
  clearTimeout(timer)
  const term = search.value.trim()
  requestNumber += 1
  matches.value = []
  failure.value = false
  loading.value = false
  if (term.length < 2) return
  const current = requestNumber
  loading.value = true
  timer = setTimeout(async () => {
    try {
      const response = await fetch(`/api/v1/admin/integrantes?limite=20&offset=0&q=${encodeURIComponent(term)}`)
      if (response.status === 401 || response.status === 403) emit('session-ended')
      if (!response.ok) throw new Error('search')
      const data = await response.json()
      if (current !== requestNumber) return
      matches.value = data.items.filter(item => item.estado === 'activo').map(item => ({
        id: item.id, label: `${item.nombres} ${item.apellidos} · ${item.documento}`,
      }))
      names.value = { ...names.value, ...Object.fromEntries(matches.value.map(item => [item.id, item.label])) }
      emit('found', matches.value)
    } catch {
      if (current === requestNumber) failure.value = true
    } finally {
      if (current === requestNumber) loading.value = false
    }
  }, 220)
}
onUnmounted(() => { clearTimeout(timer); requestNumber += 1 })
</script>

<template>
  <div class="member-picker">
    <label :for="id" class="member-picker-label">{{ label }}</label>
    <input :id="id" v-model="search" type="search" autocomplete="off"
      placeholder="Escribe nombre o documento" :aria-describedby="`${id}-hint`" @input="lookup">
    <small :id="`${id}-hint`" class="events-muted">Escribe al menos dos caracteres. Marca las coincidencias para agregarlas.</small>
    <div v-if="search.trim().length >= 2" class="member-picker-results" role="group" :aria-label="`Coincidencias para ${label}`">
      <p v-if="loading" role="status">Buscando integrantes…</p>
      <p v-else-if="failure" role="alert">No se pudo buscar. Inténtalo de nuevo.</p>
      <p v-else-if="!matches.length">No se encontraron integrantes activos.</p>
      <label v-for="item in matches" :key="item.id" class="member-picker-result" :class="{ 'is-selected': modelValue.includes(item.id) }">
        <input type="checkbox" :checked="modelValue.includes(item.id)" @change="toggle(item.id)">
        <span>{{ item.label }}</span>
      </label>
    </div>
    <div class="member-picker-selected" role="group" :aria-label="`${label}: ${modelValue.length} seleccionados`">
      <strong>Seleccionados <span class="member-picker-count">{{ modelValue.length }}</span></strong>
      <p v-if="!selected.length" class="events-muted">Aún no has seleccionado integrantes.</p>
      <ul v-else class="member-picker-chips">
        <li v-for="item in selected" :key="item.id">
          <span>{{ item.label }}</span>
          <button type="button" :aria-label="`Quitar ${item.label}`" @click="toggle(item.id)">×</button>
        </li>
      </ul>
    </div>
  </div>
</template>
