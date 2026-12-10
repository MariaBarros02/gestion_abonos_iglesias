<script setup>
import { nextTick, onMounted, onUnmounted, ref } from 'vue'
import ActionNotice from './ActionNotice.vue'
import FormField from './FormField.vue'

const eventId = Number(new URLSearchParams(location.search).get('id'))
const event = ref(null)
const form = ref({ tipo_documento_id: '', documento: '', codigo: new URLSearchParams(location.hash.slice(1)).get('codigo') || '', acepta: false })
const captcha = ref('')
const captchaElement = ref(null)
const error = ref('')
const done = ref(false)
const busy = ref(false)
let widget
let script
let disposed = false

function renderCaptcha() {
  if (disposed || !window.turnstile || !captchaElement.value || !event.value?.sitio) return
  widget = window.turnstile.render(captchaElement.value, {
    sitekey: event.value.sitio, action: 'autoinscripcion', language: 'es',
    callback: token => { captcha.value = token },
    'expired-callback': () => { captcha.value = '' },
    'error-callback': () => { error.value = 'No se pudo verificar el CAPTCHA.' },
  })
}
async function load() {
  busy.value = true
  try {
    const response = await fetch(`/api/v1/public/eventos/${eventId}/inscripcion`)
    if (!response.ok) throw new Error('El evento no permite autoinscripción en este momento.')
    event.value = await response.json()
    await nextTick()
    if (window.turnstile) renderCaptcha()
    else {
      script = document.createElement('script')
      script.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit'
      script.onload = renderCaptcha
      script.onerror = () => { error.value = 'No se pudo cargar el CAPTCHA.' }
      document.head.append(script)
    }
  } catch (e) { error.value = e.message }
  finally { busy.value = false }
}
async function submit() {
  busy.value = true
  error.value = ''
  try {
    const response = await fetch(`/api/v1/public/eventos/${eventId}/inscripcion`, {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Abonos-Request': '1' },
      body: JSON.stringify({ ...form.value, tipo_documento_id: Number(form.value.tipo_documento_id), captcha: captcha.value }),
    })
    if (!response.ok) {
      const result = await response.json()
      const messages = { ya_inscrito: 'Ya tienes una inscripción activa.', sin_cupos: 'No hay cupos disponibles.',
        codigo_invalido: 'El código no está vigente.', integrante_no_elegible: 'El integrante no cumple los requisitos.',
        evento_no_disponible: 'La inscripción está cerrada.', politica_invalida: 'La política de reserva no está disponible.',
        captcha_invalido: 'La verificación CAPTCHA venció. Inténtalo de nuevo.' }
      throw new Error(messages[result.detail] || (response.status === 503
        ? 'El servicio de inscripciones no está disponible. Inténtalo de nuevo en unos minutos.'
        : 'No se pudo registrar la inscripción. Revisa el código y tus datos.'))
    }
    done.value = true
  } catch (e) { error.value = e.message }
  finally {
    busy.value = false
    captcha.value = ''
    if (widget !== undefined) window.turnstile?.reset(widget)
  }
}
onMounted(load)
onUnmounted(() => {
  disposed = true
  if (widget !== undefined) window.turnstile?.remove(widget)
  script?.remove()
})
</script>

<template>
  <main id="contenido" class="page-width access-panel access-panel-wide" tabindex="-1">
    <h1>Inscripción a evento</h1>
    <ActionNotice v-if="error" code="sessionFailed">{{ error }}</ActionNotice>
    <section v-if="done" class="info-panel access-card space-y-3" role="status">
      <h2>Inscripción confirmada</h2><p>Tu inscripción se registró en el sistema.</p>
      <a href="/" class="button button-primary">Volver al portal</a>
    </section>
    <form v-else-if="event" class="info-panel access-card space-y-4" @submit.prevent="submit">
      <img v-if="event.tiene_imagen" class="event-enrollment-image" :src="`/api/v1/public/eventos/${eventId}/imagen`" :alt="`Imagen de ${event.nombre}`">
      <h2>{{ event.nombre }}</h2><p>{{ event.descripcion }}</p>
      <p>Inscripciones: {{ new Date(event.inscripcion_inicio).toLocaleString('es-CO') }} – {{ new Date(event.inscripcion_fin).toLocaleString('es-CO') }}</p>
      <p v-if="event.recaudo">Recaudo: {{ event.recaudo }} · Precio: {{ event.precio ?? 'Según modalidad' }}</p>
      <p>Reserva: {{ { inmediata: 'cupo inmediato', minimo: 'por abono mínimo', temporal: 'temporal' }[event.reserva?.modalidad] || 'inmediata' }}<template v-if="event.reserva?.minimo"> · Mínimo {{ event.reserva.minimo }}</template><template v-if="event.reserva?.horas"> · {{ event.reserva.horas }} horas</template></p>
      <div class="events-grid"><FormField label="Tipo de documento" required><select v-model="form.tipo_documento_id" required><option value="">Seleccionar</option>
        <option v-for="type in event.tipos_documento" :key="type.id" :value="type.id">{{ type.nombre }}</option></select></FormField>
        <FormField label="Número de documento" required><input v-model.trim="form.documento" required maxlength="80"></FormField>
        <FormField label="Código del evento" required><input v-model.trim="form.codigo" required minlength="6" maxlength="32" autocomplete="off"></FormField></div>
      <label class="events-consent"><input v-model="form.acepta" type="checkbox" required> Confirmo mi inscripción y las condiciones del evento.</label>
      <div ref="captchaElement"></div>
      <button class="button button-primary" type="submit" :disabled="busy || !captcha">Confirmar inscripción</button>
    </form>
    <p v-else-if="busy" role="status">Cargando evento…</p>
    <a v-else href="/" class="button">Volver al portal</a>
  </main>
</template>
