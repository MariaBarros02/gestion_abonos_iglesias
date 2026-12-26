/** Etiquetas visibles: conservar valores de dominio originales para filtros/operaciones. */
const labels = Object.freeze({
  activo:'Activo', activa:'Activa', inactivo:'Inactivo', finalizado:'Finalizado',
  cancelado:'Cancelado', cancelada:'Cancelada', archivado:'Archivado',
  cerrado:'Cerrado', borrador:'Borrador', pendiente:'Pendiente',
  temporal:'Temporal', asegurado:'Asegurado', sin_asegurar:'Sin asegurar',
  sin_cupo:'Sin cupo', sin_inscripcion:'Sin inscripción', liberado:'Liberado',
  vencida:'Vencida', confirmado:'Confirmado', previo:'Previo', error:'Error',
  fijo:'Fijo único', escalonado:'Fijo escalonado', variable:'Variable individual',
  voluntario:'Voluntario sin deuda', fijo_escalonado:'Fijo escalonado',
  variable_individual:'Variable individual', precio_fijo:'Precio fijo',
  reserva_temporal:'Reserva temporal', cupo_asegurado:'Cupo asegurado',
  abono:'Abono', abono_anulado:'Abono anulado', anulacion:'Anulación',
  devolucion:'Devolución', traslado_salida:'Traslado de salida',
  traslado_entrada:'Traslado de entrada', en_proceso:'En proceso',
  transferencia_bancaria:'Transferencia bancaria', no_aplica:'No aplica',
  M:'Masculino', F:'Femenino', NR:'No responde',
})
const enumerations = new Set(['estado','estado_participacion','tipo','movimiento','cupo','modalidad','genero','origen'])
export const months = ['Enero','Febrero','Marzo','Abril','Mayo','Junio',
  'Julio','Agosto','Septiembre','Octubre','Noviembre','Diciembre']

export function humanLabel(value, key = '') {
  if (value === null || value === undefined || value === '') return '—'
  if (key === 'mes' && Number.isInteger(Number(value)) && Number(value) >= 1 && Number(value) <= 12) {
    return months[Number(value) - 1]
  }
  if (!enumerations.has(key)) return value
  const raw = String(value)
  return labels[raw] || raw.replaceAll('_',' ').replace(/^./,letter=>letter.toLocaleUpperCase('es-CO'))
}
export function headingFor(key, report = '') {
  const overrides = {
    recibido: 'Total recibido', neto: 'Recaudado neto',
    origen_id: 'ID abono original', id_abono_original: 'ID abono original',
    importes_registrados: 'Importes registrados',
    estado_participacion: 'Estado de participación',
  }
  return overrides[key] || key.replaceAll('_',' ').replace(/^./,v=>v.toUpperCase())
}
