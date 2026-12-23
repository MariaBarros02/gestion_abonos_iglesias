/** Reinicia la navegación solo ante un cambio real de vista.
 * No se invoca en búsquedas, filtros, paginación ni formularios. */
export function resetViewPosition({ focusId = 'contenido' } = {}) {
  window.scrollTo({ top: 0, left: 0, behavior: 'instant' })
  // Reajuste defensivo cuando un layout futuro emplee scroll interno.
  document.querySelectorAll('.workspace-shell .access-panel').forEach(panel => {
    if (panel.scrollTop) panel.scrollTop = 0
  })
  if (focusId) document.getElementById(focusId)?.focus({ preventScroll: true })
}
