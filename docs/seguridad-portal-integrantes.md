# Portal de integrantes — revisión de seguridad y privacidad (RF-048/RF-049)

## Estado de despliegue
**No habilitar en producción hasta completar y aprobar SEG-01 / RN-048.**
El módulo se mantiene tras la variable `PUBLIC_QUERY_ENABLED=false` por defecto.
La configuración existente exige además CAPTCHA real y `PUBLIC_QUERY_PRIVACY_APPROVED=true` para habilitarlo.
No se incorporaron contraseñas, MFA ni códigos que alteren las reglas aprobadas.

## Modelo y límites
- El acceso requiere tipo y número de documento y validación CAPTCHA Turnstile en backend, acción `consulta_abonos`.
- Documento y CAPTCHA son información susceptible de conocimiento/automatización por terceros. **No demuestran la identidad del solicitante**. Éste es el riesgo residual principal; la aprobación de producción requiere evaluación y aceptación explícitas.
- Sesiones separadas de las administrativas, con tokens aleatorios no predecibles, hash SHA-256 persistido y cookie HttpOnly, SameSite Strict; Secure fuera de desarrollo local. El token no se envía por URL.
- La base de datos valida sesión, estado, consentimiento vigente y mayoría de edad por cada consulta; transcurridos diez minutos sin actividad, rechaza operaciones. No hay refresco automático periódico.
- Se permite el estado «retirado» sólo con consentimiento vigente y tratamiento no restringido; «pendiente», «archivado», «inactivo» y menores no reciben acceso.
- Las funciones SECURITY DEFINER derivan la identidad únicamente del hash de la sesión, nunca de parámetros de miembro suministrados por el navegador. Las consultas financieras omiten nombres/documentos de pagadores y beneficiarios externos.
- El módulo es de sólo lectura para finanzas; no incluye pagos, exportaciones, comprobantes ni operaciones financieras.
- Las respuestas HTTP de API conservan el encabezado `Cache-Control: no-store`. El service worker actual sólo guarda recursos offline predefinidos, sin respuestas de API.
- El portal público agrega `robots: noindex,nofollow,noarchive` a la vista personal. Los motores pueden observar una URL sin contenido financiero, pero deben respetar esta señal.

## Requisitos antes de aprobar producción
1. Validar el riesgo de suplantación por número de documento y CAPTCHA; considerar controles adicionales mediante el proceso de aprobación de cambios, sin introducirlos unilateralmente.
2. Evaluar jurídicamente la retención, consentimiento y consulta de integrantes retirados, incluida la protección de niños.
3. Ejecutar pruebas de seguridad sobre consultas sin sesión, expiradas, revocadas, alteración de parámetros, acceso a datos de terceros (IDOR/BOLA), CSRF, CAPTCHA falso/reutilizado y enumeración.
4. Realizar pruebas de carga con 100 usuarios públicos simultáneos y medir p95; revisar ejecución de funciones SECURITY DEFINER e índices por instancia.
5. Revisar políticas de seguridad del proxy y cabeceras HTTPS, no indexación y cookies.
6. Verificar que no se almacenen documentos ni detalles financieros en logs, analítica, PWA o caché.
7. Obtener aprobación formal de seguridad, privacidad y responsables institucionales, registrar fecha y versión auditadas, y **sólo después** evaluar activar `PUBLIC_QUERY_ENABLED` en producción.

## Validación técnica
- `tests/portal-integrante-financiero.sql`: escenarios sintéticos transaccionales (ROLLBACK), identidad adulta/menor/retirada, ceros iniciales, sesiones expiradas/revocadas, aislamiento de terceros y atribución financiera.
- Las pruebas de Docker/PostgreSQL/navegador no son sustituibles por una revisión estática. **No declarar superada la evaluación de producción basándose sólo en el commit.**

## Discrepancias/decisiones
- La historia HU-RF-048 solicita consulta por documento y CAPTCHA, mientras SEG-01 advierte de que estos datos no autentican plenamente; prevalece el requisito de habilitación condicionada.
- Se exige el último consentimiento registrado en estado «aceptado» para evitar reabrir datos después de su retirada. Miembros antiguos sin consentimiento válido requieren atención administrativa, no exposición automática.
- Se muestran únicamente importes de operaciones con fecha exacta consolidada en los indicadores; registros `DATE_ONLY` se preservan como pendientes de conciliación en el modelo contable, sin inventar horas.


## Unificación de Abonos y aportes (RF-048/RF-049)
- La vista del integrante utiliza un solo historial `GET /api/v1/public/mis-aportes/historial`, con búsqueda, periodo, tipo, naturaleza y paginación de máximo 10 registros.
- La función `acceso.movimientos_unificados_integrante` obtiene el identificador del integrante únicamente desde la sesión autorizada. La consulta filtra por pagador, beneficiario o participante propio mediante condiciones `OR`/`EXISTS`, sin `UNION` por rol. Cada movimiento real aparece una única vez por su ID; importes o fechas iguales **no** implican duplicados.
- Las naturalezas `propio`, `recibido`, `para_otros` y `voluntario` son etiquetas derivadas en la consulta, no estados ni registros nuevos de contabilidad.
- Anulaciones, devoluciones, correcciones y ambos lados de traslados conservan sus tipos de movimiento reales. El historial no alimenta los agregados financieros: estos siguen viniendo del resumen contable vigente y nunca se recalculan a partir de la página visible.
- Se conservan las rutas anteriores para no romper integraciones existentes. La habilitación de producción continúa condicionada a las aprobaciones y evaluaciones de seguridad y privacidad.
- Pruebas: `tests/portal-integrante-financiero.sql`, `tests/portal-integrante-activo-http.py` y `tests/browser/portal-integrante-financiero.spec.js`. Las comprobaciones estáticas no sustituyen una ejecución real de PostgreSQL, Docker y navegador.


## Códigos de consulta financiera de menores — RF-048/RF-049

La pestaña administrativa **Códigos** incluye la finalidad **Consulta de abonos de menor**.
Solo Pastoral, con sesión administrativa vigente, puede crear o revocar el código.
Para crearlo debe seleccionar el tipo de documento del menor, escribir su documento
registrado y fijar inicio/fin de vigencia; se rechaza si supera siete días.

Reglas de seguridad:
- El menor debe tener integrante activo o retirado (no restringido), consentimiento
  vigente y validación de representación/autorización **aprobada por Pastoral**.
- Cada código es un secreto aleatorio de 24 caracteres, vinculado a **un menor**
  y válido **para una sola apertura de sesión**. Se almacena el hash SHA-256;
  el texto del código solo se muestra al crearlo y no puede recuperarse del listado.
- En **Abonos y aportes**, el visitante indica tipo/número de documento del menor,
  código pastoral y CAPTCHA Turnstile. Los adultos continúan sin código.
- La sesión se guarda en cookie HttpOnly, Secure en HTTPS y SameSite Strict, dura
  diez minutos de inactividad y queda ligada al código específico.
- Al caducar o revocarse el código se invalida cualquier sesión derivada.
  También se comprueba en cada consulta el consentimiento y la aprobación de
  representación vigentes. No pueden consultarse identificadores de otros menores.
- El listado de códigos muestra solo el menor de destino, fechas, uso y estado.
  No se integra con los códigos de evento o autorregistro.
- No es necesario poner `PUBLIC_MINOR_FINANCIAL_QUERY_ENABLED=true`: esa bandera
  antigua sigue **prohibiendo el acceso genérico por documento** y debe permanecer
  en `false`. El acceso delegado utiliza únicamente la función SQL especializada.
- Se mantiene el control global `PUBLIC_QUERY_ENABLED` y las aprobaciones
  `PUBLIC_QUERY_PRIVACY_APPROVED` / `PUBLIC_QUERY_SECURITY_APPROVED` en
  producción. El nuevo tipo de código **no elude** esos requisitos.

Migración: `056-codigos-consulta-financiera-menores.sql`.
Pruebas SQL: `tests/portal-integrante-financiero.sql` (transaccionales, ROLLBACK).
Pruebas de navegador: `tests/browser/portal-integrante-financiero.spec.js`.
Contrato estático: `tests/portal_minor_access_contract.py`.
