<script setup>
import { onMounted, ref } from 'vue'
import ActionNotice from './ActionNotice.vue'
import FormField from './FormField.vue'
import ImageUpload from './ImageUpload.vue'
import MoneyInput from './MoneyInput.vue'

const emit = defineEmits(['created', 'session-ended'])
const dialog = ref(null)
const categories = ref([])
const members = ref([])
const fund = ref(null)
const busy = ref(false)
const error = ref('')
const notice = ref('')
const toUtc = value => value ? new Date(value).toISOString() : null
async function api(path, method = 'GET', data) {
  const response = await fetch(`/api/v1/admin/${path}`, method === 'GET' ? undefined : {
    method, headers: { 'X-Abonos-Request': '1', 'Content-Type': 'application/json' }, body: JSON.stringify(data),
  })
  if ([401, 403].includes(response.status)) emit('session-ended')
  if (!response.ok) throw new Error('No se pudo completar la acción. Revisa los datos y vuelve a intentarlo.')
  return response.json()
}
async function open() {
  error.value = ''
  fund.value = { nombre: '', descripcion: '', imagen: null, categoria_id: '', responsable_id: '',
    modalidad: 'fijo', precio: '', meta: '', inicio: '', fin: '', estado: 'activo',
    publico: false, publicado: false, permanente: false }
  try {
    const [catalog, page] = await Promise.all([api('catalogos/categorias'), api('integrantes?limite=50&offset=0')])
    categories.value = catalog.filter(x => x.activo)
    members.value = page.items.filter(x => x.estado === 'activo')
    dialog.value?.showModal()
  } catch (e) { error.value = e.message }
}
async function save() {
  busy.value = true
  error.value = ''
  try {
    await api('recaudos', 'POST', { ...fund.value, categoria_id: Number(fund.value.categoria_id),
      responsable_id: fund.value.responsable_id || null,
      precio: fund.value.modalidad === 'fijo' ? fund.value.precio : null,
      meta: fund.value.meta || null, inicio: toUtc(fund.value.inicio), fin: toUtc(fund.value.fin) })
    dialog.value.close()
    notice.value = 'Recaudo creado.'
    emit('created')
  } catch (e) { error.value = e.message }
  finally { busy.value = false }
}
</script>

<template>
  <div class="events-actions"><button class="button button-primary" type="button" @click="open">Crear recaudo</button></div>
  <ActionNotice v-if="notice" code="saved">{{ notice }}</ActionNotice>
  <ActionNotice v-if="error" code="sessionFailed">{{ error }}</ActionNotice>
  <dialog ref="dialog" class="member-dialog" @close="fund = null"><form v-if="fund" class="access-card space-y-4" @submit.prevent="save">
    <div class="member-dialog-heading"><h3>Crear recaudo</h3><button type="button" class="button button-secondary" @click="dialog.close()">Cerrar</button></div>
    <p v-if="error" class="minor-modal-error" role="alert">{{ error }}</p>
    <div class="events-grid">
      <FormField label="Nombre" required><input v-model="fund.nombre" required maxlength="160"></FormField>
      <FormField label="Descripción"><textarea v-model="fund.descripcion" rows="2" maxlength="10000"></textarea></FormField>
      <FormField label="Imagen"><ImageUpload v-model="fund.imagen" /></FormField>
      <FormField label="Categoría" required><select v-model="fund.categoria_id" required><option value="" disabled>Seleccionar categoría</option><option v-for="c in categories" :key="c.id" :value="c.id">{{ c.nombre }}</option></select></FormField>
      <FormField label="Modalidad" required><select v-model="fund.modalidad" required><option value="fijo">Fijo único</option><option value="escalonado">Fijo escalonado</option><option value="variable">Variable individual</option><option value="voluntario">Voluntario</option></select></FormField>
      <FormField v-if="fund.modalidad === 'fijo'" label="Precio único" required><MoneyInput v-model="fund.precio" required /></FormField>
      <FormField label="Meta"><MoneyInput v-model="fund.meta" /></FormField>
      <FormField label="Inicio"><input v-model="fund.inicio" type="datetime-local"></FormField>
      <FormField label="Fin"><input v-model="fund.fin" type="datetime-local"></FormField>
      <FormField label="Responsable"><select v-model="fund.responsable_id"><option value="">Sin asignar</option><option v-for="m in members" :key="m.id" :value="m.id">{{ m.nombres }} {{ m.apellidos }}</option></select></FormField>
      <FormField label="Estado" required><select v-model="fund.estado" required><option value="borrador">Borrador</option><option value="activo">Activo</option></select></FormField>
      <label class="events-toggle events-span"><input v-model="fund.publico" type="checkbox"><span class="events-toggle-copy"><strong>Visible públicamente</strong><small>El recaudo aparecerá en el portal cuando se publique.</small></span></label>
    </div>
    <div class="member-dialog-actions"><button class="button button-secondary" type="button" @click="dialog.close()">Cancelar</button><button class="button button-primary" type="submit" :disabled="busy">Crear recaudo</button></div>
  </form></dialog>
</template>
