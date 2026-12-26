<script setup>
import { computed } from 'vue'
import { t } from './i18n.js'

const props = defineProps({
  offset: { type: Number, default: 0 },
  next: { type: Number, default: null },
  total: { type: Number, default: null },
  pageSize: { type: Number, default: 10 },
  visibleCount: { type: Number, default: 0 },
  busy: Boolean,
  hideSinglePageControls: { type:Boolean, default:false },
  paginationLabel: { type: String, default: '' },
})
const emit = defineEmits(['page'])
const knownTotal = computed(() => props.total !== null && Number.isFinite(props.total))
const currentPage = computed(() => Math.floor(props.offset / props.pageSize) + 1)
const pageCount = computed(() => knownTotal.value ? Math.max(1, Math.ceil(props.total / props.pageSize)) : null)
const rangeStart = computed(() => props.visibleCount ? props.offset + 1 : 0)
const rangeEnd = computed(() => props.offset + props.visibleCount)
const pages = computed(() => {
  if (!knownTotal.value) return []
  const last = pageCount.value
  const current = currentPage.value
  const visible = new Set([1, last])
  for (let n = Math.max(1, current - 2); n <= Math.min(last, current + 2); n++) visible.add(n)
  const sorted = [...visible].sort((a,b) => a-b)
  const out = []
  sorted.forEach((page,index) => {
    if (index && page - sorted[index-1] > 1) out.push({ type: 'gap', key: 'gap-'+page })
    out.push({ type:'page', number:page, key:String(page) })
  })
  return out
})
function go(page) {
  if (props.busy || page < 1 || (knownTotal.value && page > pageCount.value) || page === currentPage.value) return
  emit('page', (page - 1) * props.pageSize)
}
</script>

<template>
  <nav class="data-table-pagination" :aria-label="paginationLabel || t('pagination')">
    <span class="sr-only" aria-live="polite">{{ t('page') }} {{ currentPage }} {{ t('uiRecordsOf') }} {{ pageCount || currentPage }}</span>
    <div class="data-table-pagination-summary" aria-live="polite">
      <span v-if="knownTotal">{{ t('uiRecordsShown') }} {{ rangeStart }}–{{ rangeEnd }} {{ t('uiRecordsOf') }} {{ total }} {{ t('uiRecords') }}</span>
      <span v-else>{{ t('uiRecordsShown') }} {{ rangeStart }}–{{ rangeEnd }} {{ t('uiRecords') }}</span>
      
    </div>
    <div v-if="!hideSinglePageControls || !knownTotal || pageCount > 1" class="data-table-pagination-controls">
      <button type="button" class="button" :disabled="busy || offset === 0" @click="go(currentPage - 1)">{{ t('previousPage') }}</button>
      <template v-for="entry in pages" :key="entry.key">
        <span v-if="entry.type === 'gap'" class="data-table-ellipsis" aria-hidden="true">…</span>
        <button v-else type="button" class="data-table-page-button"
          :class="{ 'data-table-page-button--current': currentPage === entry.number }"
          :aria-label="`${t('uiPageGoto')} ${entry.number}`" :aria-current="currentPage === entry.number ? 'page' : undefined"
          :disabled="busy || currentPage === entry.number" @click="go(entry.number)">{{ entry.number }}</button>
      </template>
      <button type="button" class="button" :disabled="busy || (knownTotal ? currentPage >= pageCount : next === null)"
        @click="knownTotal ? go(currentPage + 1) : emit('page', next)">{{ t('nextPage') }}</button>
    </div>
  </nav>
</template>
