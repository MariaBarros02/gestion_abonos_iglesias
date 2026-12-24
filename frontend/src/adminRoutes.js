/** Administrative pages and their canonical browser paths. Server authorization remains authoritative. */
export const ADMIN_PAGES = {
  tecnico: [
    { path: '/admin/tecnico/configuracion', label: 'instanceSettings', module: 'technical', tab: 'instance' },
    { path: '/admin/tecnico/acceso-pastoral', label: 'pastoralAccess', module: 'technical', tab: 'access' },
    { path: '/admin/tecnico/infraestructura', label: 'infrastructure', module: 'technical', tab: 'infrastructure' },
    { path: '/admin/tecnico/respaldos', label: 'backups', module: 'technical', tab: 'backups' },
  ],
  pastoral: [
    { path: '/admin/dashboard', label: 'Dashboard', module: 'dashboard' },
    { path: '/admin/reportes', label: 'Reportes', module: 'reports' },
    { path: '/admin/integrantes', label: 'members', module: 'members' },
    { path: '/admin/abonos', label: 'Abonos', module: 'payments' },
    { path: '/admin/importaciones', label: 'Importaciones', module: 'imports' },
    { path: '/admin/menores', label: 'minorAuthorization', module: 'minors' },
    ...[
      ['eventos', 'eventsNav'], ['politicas-privacidad', 'privacy'],
      ['usuarios', 'users'], ['institucion', 'institution'], ['codigos', 'codes'], ['auditoria', 'audit'],
    ].map(([tab, label]) => ({ path: `/admin/pastoral/${tab}`, label, module: 'pastoral', tab })),
  ],
  operador: [
    { path: '/admin/dashboard', label: 'Dashboard', module: 'dashboard' },
    { path: '/admin/reportes', label: 'Reportes', module: 'reports' },
    { path: '/admin/integrantes', label: 'members', module: 'members' },
    { path: '/admin/abonos', label: 'Abonos', module: 'payments' },
    { path: '/admin/importaciones', label: 'Importaciones', module: 'imports' },
    { path: '/admin/menores', label: 'minorAuthorization', module: 'minors' },
  ],
}

/** @returns {object|undefined} A page available to this role, without granting API permission. */
export function pageFor(path, role) {
  return ADMIN_PAGES[role]?.find((page) => page.path === path)
}
