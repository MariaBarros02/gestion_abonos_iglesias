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
  <main id="contenido" class="enrollment-page" tabindex="-1">
    <div class="page-width">
      <header class="enrollment-intro enrollment-intro-refined">
        <div class="enrollment-intro-copy">
          <span class="enrollment-eyebrow"><span aria-hidden="true">✦</span> EVENTOS DE LA COMUNIDAD</span>
          <h1>Tu próximo encuentro comienza aquí.</h1>
          <p>Conoce el evento, revisa sus condiciones y completa tu inscripción con tranquilidad.</p>
        </div>
        <a class="enrollment-back-link" href="/"><span aria-hidden="true">←</span> Volver a eventos</a>
      </header>
      <div v-if="busy && !event" class="enrollment-status info-panel" role="status" aria-live="polite">
        <span class="enrollment-spinner" aria-hidden="true"></span><h2>Preparando tu inscripción…</h2>
        <p>Estamos consultando los datos y las condiciones del evento.</p>
      </div>
      <div v-else-if="done" class="enrollment-status enrollment-complete info-panel" role="status">
        <span class="enrollment-status-icon" aria-hidden="true">✓</span>
        <h2>¡Tu inscripción fue registrada!</h2>
        <p>Hemos guardado tu solicitud correctamente. Recuerda que la confirmación del cupo depende de la política de reserva del evento.</p>
        <a href="/" class="button button-primary">Volver al portal</a>
      </div>
      <template v-else-if="event">
        <div v-if="error" class="minor-modal-error enrollment-alert" role="alert">{{ error }}</div>
        <div class="enrollment-layout">
          <div class="enrollment-information">
            <section class="enrollment-event-card">
              <div class="enrollment-cover" :class="{ 'enrollment-cover-placeholder': !event.tiene_imagen }">
                <img v-if="event.tiene_imagen" :src="`/api/v1/public/eventos/${eventId}/imagen`" :alt="`Imagen de ${event.nombre}`">
                <span v-else class="enrollment-cover-mark" aria-hidden="true">✦</span>
                <div class="enrollment-cover-label"><span aria-hidden="true">●</span> Inscripción abierta</div>
              </div>
              <div class="enrollment-card-body">
                <p class="enrollment-overline">UN ESPACIO PARA CONECTAR</p>
                <h2>{{ event.nombre }}</h2>
                <p v-if="event.descripcion?.trim()" class="enrollment-event-excerpt">{{ event.descripcion }}</p>
                <div class="enrollment-highlights">
                  <div><span class="enrollment-highlight-icon" aria-hidden="true">◷</span><div><strong>Periodo de inscripción</strong>
                    <span>{{ new Date(event.inscripcion_inicio).toLocaleString('es-CO', { dateStyle: 'medium', timeStyle: 'short' }) }} al
                    {{ new Date(event.inscripcion_fin).toLocaleString('es-CO', { dateStyle: 'medium', timeStyle: 'short' }) }}</span></div></div>
                  <div><span class="enrollment-highlight-icon" aria-hidden="true">▣</span><div><strong>Reserva del cupo</strong>
                    <span>{{ { inmediata: 'Cupo inmediato', minimo: 'Por abono mínimo', temporal: 'Reserva temporal' }[event.reserva?.modalidad] || 'Inmediata' }}
                      <template v-if="event.reserva?.minimo"> · Mínimo: {{ event.reserva.minimo }}</template>
                      <template v-if="event.reserva?.horas"> · {{ event.reserva.horas }} horas</template></span></div></div>
                  <div v-if="event.recaudo"><span class="enrollment-highlight-icon" aria-hidden="true">◈</span>
                    <div><strong>Recaudo asociado</strong><span>{{ event.recaudo }} · {{ event.precio ?? 'Precio según modalidad' }}</span></div></div>
                </div>
              </div>
            </section>
            <section class="enrollment-description-card" aria-labelledby="enrollment-about-heading">
              <p class="enrollment-overline">CONOCE MÁS</p>
              <h2 id="enrollment-about-heading">Acerca de este evento</h2>
              <p class="enrollment-description">{{ event.descripcion?.trim() || 'Próximamente compartiremos más detalles sobre este encuentro. Consulta las condiciones de inscripción y confirma tu participación.' }}</p>
              <div v-if="event.recaudo" class="enrollment-fund-description">
                <h3>Sobre el recaudo: {{ event.recaudo }}</h3>
                <p>{{ event.recaudo_descripcion?.trim() || 'Este evento tiene un recaudo asociado. Consulta el precio y la política de reserva antes de continuar.' }}</p>
              </div>
            </section>
          </div>
          <section class="enrollment-form-card" aria-labelledby="enrollment-form-heading">
            <div class="enrollment-form-header">
              <span class="enrollment-step">INSCRIPCIÓN EN LÍNEA</span>
              <span class="enrollment-step-label"><span aria-hidden="true">●</span> FORMULARIO SEGURO</span>
            </div>
            <h2 id="enrollment-form-heading">Reserva tu participación</h2>
            <p class="enrollment-form-copy">Identifícate como integrante y utiliza el código que recibiste para confirmar tu solicitud.</p>
            <div class="enrollment-form-progress" aria-hidden="true"><span></span><span></span><span></span></div>
            <form class="enrollment-form-fields" @submit.prevent="submit">
              <FormField label="Tipo de documento" required>
                <select v-model="form.tipo_documento_id" required>
                  <option value="">Selecciona tu documento</option>
                  <option v-for="type in event.tipos_documento" :key="type.id" :value="type.id">{{ type.nombre }}</option>
                </select>
              </FormField>
              <FormField label="Número de documento" required>
                <input v-model.trim="form.documento" required maxlength="80" autocomplete="off" placeholder="Ingresa tu número de documento">
              </FormField>
              <FormField label="Código del evento" required>
                <input v-model.trim="form.codigo" required minlength="6" maxlength="32" autocomplete="off" placeholder="Código de inscripción">
              </FormField>
              <div class="enrollment-security">
                <span class="enrollment-security-icon" aria-hidden="true">✓</span><span>Tu información se utiliza para validar la inscripción de forma segura.</span>
              </div>
              <label class="enrollment-confirmation"><input v-model="form.acepta" type="checkbox" required>
                <span>Confirmo mi inscripción y acepto las condiciones del evento y la política de reserva indicada.</span>
              </label>
              <div ref="captchaElement" class="enrollment-captcha" aria-label="Verificación de seguridad"></div>
              <button class="button button-primary enrollment-submit" type="submit" :disabled="busy || !captcha">
                {{ busy ? 'Validando inscripción…' : 'Confirmar inscripción' }} <span aria-hidden="true">→</span>
              </button>
              <p class="enrollment-footnote">Tu inscripción se confirma en el sistema; la asignación del cupo depende de la disponibilidad y las condiciones aplicables.</p>
            </form>
          </section>
        </div>
      </template>
      <div v-else class="enrollment-status info-panel" role="alert">
        <h2>No pudimos mostrar este evento</h2>
        <p>{{ error || 'Es posible que la inscripción no esté disponible o que el evento haya finalizado.' }}</p>
        <a href="/" class="button button-primary">Volver al portal público</a>
      </div>
    </div>
  </main>
</template>
