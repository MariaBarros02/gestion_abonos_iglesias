<script setup>
import { t } from './i18n.js'

defineProps({
  columns: { type: Array, required: true },
  rows: { type: Array, required: true },
  rowKey: { type: String, default: 'id' },
  offset: { type: Number, default: 0 },
  next: { type: Number, default: null },
  pageSize: { type: Number, default: 10 },
  busy: Boolean,
  emptyLabel: { type: String, default: '' },
  paginationLabel: { type: String, default: '' },
})
const emit = defineEmits(['page'])
</script>

<template>
  <div class="data-table-scroll">
    <table class="data-table">
      <thead><tr><th v-for="column in columns" :key="column.key" scope="col">{{ column.label }}</th></tr></thead>
      <tbody>
        <tr v-for="row in rows" :key="row[rowKey]" :class="{ 'data-table-selected': row.selected }">
          <td v-for="column in columns" :key="column.key" :class="{ 'data-table-actions': column.key === 'actions' }">
            <slot :name="column.key" :row="row">{{ row[column.key] ?? '—' }}</slot>
          </td>
        </tr>
        <tr v-if="!rows.length"><td :colspan="columns.length" class="data-table-empty"><span class="admin-empty-state">{{ emptyLabel || t('noAdminItems') }}</span></td></tr>
      </tbody>
    </table>
  </div>
  <nav class="data-table-pagination" :aria-label="paginationLabel || t('pagination')">
    <button type="button" class="button" :disabled="busy || offset === 0" @click="emit('page', Math.max(0, offset - pageSize))">{{ t('previousPage') }}</button>
    <span aria-live="polite">{{ t('page') }} {{ Math.floor(offset / pageSize) + 1 }}</span>
    <button type="button" class="button" :disabled="busy || next === null" @click="emit('page', next)">{{ t('nextPage') }}</button>
  </nav>
</template>
