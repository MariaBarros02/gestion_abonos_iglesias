# Evaluación de seguridad y privacidad — Portal de integrantes RF-048/RF-049

**Fecha de revisión:** 2026-12-26  
**Ámbito:** Portal financiero personal, sesiones, CAPTCHA, backend PostgreSQL, UI y despliegue.  
**Decisión actual:** **NO GO — no habilitar en producción.**  
**Motivo:** identidad acreditada insuficientemente y falta aprobación jurídica/institucional documentada. Ninguna prueba funcional sustituye esa autorización.

## Referencias oficiales y criterios

- Colombia, Ley Estatutaria 1581 de 2012: tratamiento de datos personales y datos sensibles (incluidas creencias religiosas). Fuente: https://www.funcionpublica.gov.co/eva/gestornormativo/norma.php?i=49981
- Decreto 1377 de 2013, artículo 20: quien ejerce el derecho de consulta debe acreditar suficientemente su identidad; representantes deben acreditar esa calidad. Fuente: https://www.funcionpublica.gov.co/eva/gestornormativo/norma.php?i=53646
- OWASP ASVS 5.0, V7 (gestión de sesiones): https://github.com/OWASP/ASVS/blob/master/5.0/en/0x16-V7-Session-Management.md
- Reglas del proyecto: RN-048, RN-049, SEG-01, PRI-01 y TEC-01, fuente `Catalogo_reglas_negocio_v1_1.docx`.

Esta es una revisión técnica inicial, **no** un concepto jurídico ni una auditoría externa independiente.

## Inventario de controles implementados

| Control | Evidencia de código | Estado |
| --- | --- | --- |
| Módulo apagado por defecto | `PUBLIC_QUERY_ENABLED=false` | Implementado |
| Doble aprobación para activar producción | `PUBLIC_QUERY_PRIVACY_APPROVED` y `PUBLIC_QUERY_SECURITY_APPROVED` | Implementado, aprobaciones **pendientes** |
| CAPTCHA validado contra proveedor | `app/captcha.py`, acción `consulta_abonos` | Implementado; probar contra el proveedor |
| Tipo y documento como texto | `MemberFinancialPortal.vue`, `member_portal.py` | Implementado |
| Cookie separada de administración | `abonos_consulta_integrante`, HttpOnly / SameSite Strict; Secure salvo desarrollo local | Implementado |
| Sesión en BD con inactividad de 10 min | `acceso.integrante_de_consulta` | Implementado; prueba de expiración requerida |
| Autorización por titular | Funciones `acceso.*consulta_integrante` toman el titular de la sesión | Implementado; pruebas IDOR/BOLA requeridas |
| Menores y estados no elegibles | `acceso.abrir_consulta_integrante` y revalidación en sesión | Implementado; verificación configuraciones pendiente |
| Retiro del consentimiento | Último consentimiento debe ser «aceptado» | Implementado; revisión legal pendiente |
| Limitación de datos de terceros | Consultas no retornan datos identificativos de pagadores/beneficiarios ajenos | Implementado; pruebas negativas requeridas |
| Sin modificaciones financieras | Sólo GET de información financiera; POST para identificación y cierre | Implementado |
| Sin datos financieros persistidos en caché | Respuestas `no-store`, service worker almacena sólo offline estático | Implementado; inspección de navegador pendiente |
| No indexación | Meta robots + cabecera `X-Robots-Tag` en API | Implementado |
| Auditoría mínima | Migración 051 registra apertura/cierre sin documentos o tokens | Implementado |
| Límite técnico por IP | No implementado en el módulo | **Pendiente** |

## Matriz de riesgos residuales

| ID | Riesgo | Severidad | Tratamiento exigido |
| --- | --- | --- | --- |
| S-01 | Tercero conoce tipo/número de documento y resuelve CAPTCHA; obtiene datos financieros y evidencia de vinculación religiosa | **CRÍTICA** | Decisión formal sobre un mecanismo suficiente de acreditación de identidad. No añadir contraseñas/MFA/códigos sin aprobación de cambios de reglas. **Bloquea producción.** |
| S-02 | Fuerza bruta manual, enumeración o automatización distribuida pese a CAPTCHA | ALTA | Evaluar cuota por IP/origen y vigilancia de patrones con respuestas equivalentes; nunca bloquear permanentemente a un integrante por intentos fallidos. |
| S-03 | Información asociada a prácticas religiosas puede inferir convicciones sensibles | ALTA | Evaluación de impacto y autorización compatible con finalidad; validación del responsable de tratamiento y asesor jurídico. **Bloquea producción.** |
| S-04 | Integrante retirado conserva información histórica durante una retención no aprobada | ALTA | Validar políticas, evidencia de consentimiento, retiro, finalidades y plazo legal aplicable. |
| S-05 | Sesión recuperable por navegador compartido o BFCache | MEDIA | Validar navegación Atrás, cierre de sesión, pagehide/pageshow y revocación en servidor. |
| S-06 | Fecha de recepción histórica sin hora y reversos de movimientos | MEDIA | Conciliación con módulos administrativos y pruebas financieras de extremos. |
| S-07 | Carga y latencia desconocidas bajo 100 usuarios públicos / 5 administrativos | MEDIA | Ejecutar carga representativa y documentar p95 y tasa de errores. |
| S-08 | Configuración HTTPS, cookies, CORS, proxy y CSP real de producción no observada | ALTA | Verificar en el ambiente objetivo antes de activar flags. |
| S-09 | Accesibilidad, móvil y manejo de tiempos de sesión | MEDIA | Auditoría WCAG 2.2 AA con tecnología asistiva y dispositivos reales. |

## Evidencia de pruebas y límites

Pruebas automatizadas disponibles:
- `tests/portal-integrante-financiero.sql`: reglas financieras, retirada, menor, expiración/revocación, separación de personas e IDOR.
- `tests/portal-integrante-http.py`: endpoints cerrados con feature flag desactivado.
- `tests/portal-integrante-fixtures.sql` y `tests/portal-integrante-activo-http.py`: pruebas HTTP reales en entorno aislado con cuentas ficticias y claves oficiales de prueba Turnstile.
- `tests/browser/portal-integrante-financiero.spec.js`: interfaz con respuestas HTTP simuladas.
- `scripts/test-member-portal.sh`: ejecución aislada de Docker Compose en desarrollo; habilita el portal **sólo en el contenedor de pruebas**, limpia el volumen de pruebas al salir.
- `.github/workflows/ci.yaml`: trabajo `seguridad_portal`.

**Criterio para afirmar un resultado:** disponer de un registro de ejecución exitoso. La presencia del código o de una prueba sin ejecutar no equivale a «aprobado». Las pruebas con fixtures/mock no demuestran robustez ante atacantes ni sustituyen penetración externa.

## Resultados de la integración aislada

**Evidencia de ejecución real:** trabajo `seguridad_portal` en GitHub Actions,
por ejemplo commit `88f557637753e1633d71b3035ee7f55a1acbe1a9`, trabajo
`160855174552` (2026-12-26).

- Migraciones aplicadas en un PostgreSQL 17.12 de prueba.
- Prueba HTTP de identificación de adultos, retirada, bloqueo de menor, consulta de
  compromisos propios, separación de donante/beneficiario, IDOR/BOLA negativo,
  filtros y cierre: **aprobada**.
- Sesiones independientes: 100; solicitudes simultáneas: 100;
  errores HTTP: **0**; p50: **1.404 ms**; p95: **1.660 ms**; máximo: **1.795 ms**.
- Los importes se serializan como decimales exactos después de corregir un
  fallo detectado en la primera ejecución.
- El ambiente de CI no representa la VPS productiva: rendimiento,
  contingencia y carga mixta administrativa **no aprobados**.
- La legalidad y suficiencia de la acreditación de identidad no se demuestra
  mediante estas pruebas.

**Importante:** las ejecuciones de otros trabajos (integración administrativa y
navegador) pueden fallar por regresiones independientes. Confirmar el estado de
cada uno para el commit de cierre; no extrapolar el resultado del trabajo
`seguridad_portal` al resto de módulos.

## Acta de decisión y responsables (sin aprobar)

| Campo | Valor |
| --- | --- |
| Release / commit evaluado | Pendiente de congelar después de finalizar regresiones |
| Ambiente y versión PostgreSQL | Pendiente de certificar |
| Resultado pruebas funcionales y de seguridad | Pendiente de confirmar por evidencias |
| Resultado revisión jurídica / privacidad | **PENDIENTE** |
| Medida de acreditación suficiente de identidad | **PENDIENTE** |
| Evaluación de impacto sobre datos sensibles | **PENDIENTE** |
| Aceptación de riesgos residuales | **PENDIENTE** |
| Responsable institucional del tratamiento | Sin firma / pendiente |
| Responsable de seguridad | Sin firma / pendiente |
| Responsable jurídico / protección de datos | Sin firma / pendiente |
| Autorización para producción | **NO OTORGADA** |

No declarar cierre de RF-048/049 ni activar los flags de producción hasta contar con evidencia satisfactoria y firmas/refrendos correspondientes.
