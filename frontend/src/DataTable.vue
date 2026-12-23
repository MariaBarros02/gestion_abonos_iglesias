<script setup>
import { computed } from 'vue'
import { t } from './i18n.js'

const props = defineProps({
  columns: { type: Array, required: true },
  rows: { type: Array, required: true },
  rowKey: { type: String, default: 'id' },
  offset: { type: Number, default: 0 },
  next: { type: Number, default: null },
  total: { type: Number, default: null },
  pageSize: { type: Number, default: 10 },
  busy: Boolean,
  emptyLabel: { type: String, default: '' },
  paginationLabel: { type: String, default: '' },
})
const emit = defineEmits(['page'])
const knownTotal = computed(() => props.total !== null && Number.isFinite(props.total))
const currentPage = computed(() => Math.floor(props.offset / props.pageSize) + 1)
const pageCount = computed(() => knownTotal.value ? Math.max(1, Math.ceil(props.total / props.pageSize)) : null)
const rangeStart = computed(() => props.rows.length ? props.offset + 1 : 0)
const rangeEnd = computed(() => props.offset + props.rows.length)
const pages = computed(() => {
  if (!knownTotal.value) return []
  const last = pageCount.value
  const current = currentPage.value
  const visible = new Set([1, last])
  for (let n = Math.max(1, current - 2); n <= Math.min(last, current + 2); n++) visible.add(n)
  const sorted = [...visible].sort((a, b) => a - b)
  const output = []
  sorted.forEach((page, index) => {
    if (index && page - sorted[index - 1] > 1) output.push({ type: 'gap', key: 'gap-' + page })
    output.push({ type: 'page', number: page, key: String(page) })
  })
  return output
})
function go(page) {
  if (props.busy || page < 1 || (knownTotal.value && page > pageCount.value) || page === currentPage.value) return
  emit('page', (page - 1) * props.pageSize)
}
</script>

<template>
  <div class="data-table-scroll">
    <table class="data-table">
      <thead><tr><th v-for="column in columns" :key="column.key" scope="col" :class="column.class">{{ column.label }}</th></tr></thead>
      <tbody>
        <tr v-for="row in rows" :key="row[rowKey]" :class="{ 'data-table-selected': row.selected }">
          <td v-for="column in columns" :key="column.key" :class="[column.class, { 'data-table-actions': column.key === 'actions' }]">
            <slot :name="column.key" :row="row">{{ row[column.key] ?? '—' }}</slot>
          </td>
        </tr>
        <tr v-if="!rows.length"><td :colspan="columns.length" class="data-table-empty"><span class="admin-empty-state">{{ emptyLabel || t('noAdminItems') }}</span></td></tr>
      </tbody>
    </table>
  </div>
  <nav class="data-table-pagination" :aria-label="paginationLabel || t('pagination')">
    <span class="sr-only" aria-live="polite">{{ t('page') }} {{ currentPage }} {{ t('uiRecordsOf') }} {{ pageCount || currentPage }}</span>
    <div class="data-table-pagination-summary" aria-live="polite">
      <span v-if="knownTotal">{{ t('uiRecordsShown') }} {{ rangeStart }}–{{ rangeEnd }} {{ t('uiRecordsOf') }} {{ total }} {{ t('uiRecords') }}</span>
      <span v-else>{{ t('uiRecordsShown') }} {{ rangeStart }}–{{ rangeEnd }} {{ t('uiRecords') }}</span>
      
    </div>
    <div class="data-table-pagination-controls">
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
