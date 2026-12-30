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

La sección **Administración → Códigos** ofrece la finalidad
**Consulta de abonos de menores (código general)**. Pastoral crea un único código
aleatorio de 24 caracteres que puede utilizarse con distintos documentos de
menores elegibles, en lugar de generar un código nuevo para cada menor.
La consulta pública sigue requiriendo documento, código y CAPTCHA.

- Solo Pastoral puede emitir y revocar códigos. Se guarda exclusivamente el
  hash SHA-256; el valor visible se devuelve una sola vez al crearlo.
- Los códigos generales vencen en la **fecha de finalización configurada por Pastoral** y tienen un máximo de
  **200 aperturas de consulta**. Al alcanzar ese límite o al ser revocados,
  no permiten abrir nuevas sesiones. La revocación invalida sesiones derivadas.
- **Solo pueden consultarse menores con consentimiento vigente y la última
  validación de representación/autorización aprobada por Pastoral**.
- Cada sesión queda asociada al integrante consultado (no a todos los menores),
  con cookies HttpOnly/SameSite Strict y un máximo de 10 minutos de inactividad.
  Los cambios de consentimiento o revocación se comprueban en cada acceso.
- Los códigos individuales anteriores siguen siendo válidos durante su
  vigencia original; los nuevos códigos son generales y se emiten sin elegir
  documento particular.
- **Riesgo residual:** cualquier persona que obtenga el código general y
  conozca el documento de un menor autorizado podría consultar información
  financiera de ese menor. El código compartido no identifica a su portador
  ni demuestra ser representante legal. Para datos reales recomendamos
  sustituir este esquema por emisión específica por menor o una identidad
  delegada verificada. No compartir los códigos de manera pública.
- No habilitar `PUBLIC_MINOR_FINANCIAL_QUERY_ENABLED`: continúa bloqueando
  consultas genéricas por documento. Las banderas `PUBLIC_QUERY_ENABLED`,
  `PUBLIC_QUERY_PRIVACY_APPROVED` y `PUBLIC_QUERY_SECURITY_APPROVED`
  siguen condicionando la función completa.
- Las migraciones `056` y `057` se ejecutan en orden. En Docker Compose
  se reaplican en cada arranque; en Render se registran por checksum.
- La página de Códigos carga eventos, códigos de inscripción y códigos de
  menores **de forma independiente**, para que un fallo en una consulta no
  oculte las otras opciones.
