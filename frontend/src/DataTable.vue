<script setup>
import TablePagination from './TablePagination.vue'
import { t } from './i18n.js'

const emit = defineEmits(['page'])

defineProps({
  columns: { type: Array, required: true },
  rows: { type: Array, required: true },
  rowKey: { type: String, default: 'id' },
  offset: { type: Number, default: 0 },
  next: { type: Number, default: null },
  total: { type: Number, default: null },
  pageSize: { type: Number, default: 10 },
  busy: Boolean,
  hideSinglePageControls: { type:Boolean, default:false },
  emptyLabel: { type: String, default: '' },
  paginationLabel: { type: String, default: '' },
})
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
  <TablePagination :offset="offset" :next="next" :total="total" :page-size="pageSize"
    :visible-count="rows.length" :busy="busy" :hide-single-page-controls="hideSinglePageControls" :pagination-label="paginationLabel" @page="emit('page', $event)" />
</template>
