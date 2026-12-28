# Despliegue de Gestión Abonos Iglesias en Render Free (ambiente de demostración)

> **No apto para producción definitiva ni datos reales de integrantes.** Render Free suspende servicios inactivos, tiene una base PostgreSQL que vence a los 30 días y carece de varias garantías operativas. No se ha creado ninguna cuenta ni servicio de Render: esta guía permite desplegarlo manualmente.

## Arquitectura elegida

```text
Navegador (HTTPS *.onrender.com)
       |
       v
Render Web Service Free — Dockerfile.render, PORT dinámico, 1 worker
  FastAPI /api/... + Vue/Vite/PWA (archivos estáticos en el mismo dominio)
       |
       | DATABASE_URL (interna de Render)
       v
Render PostgreSQL Free — PostgreSQL 17, DB abonos
```

**Dos recursos gratuitos**, no tres. Se descartó el Static Site independiente: las sesiones actuales dependen de cookies HTTP-only con `SameSite=Strict`, cabecera `X-Abonos-Request`, rutas relativas `/api/` y protección de mismo origen. Separar dominios exige rediseñar las cookies y el proxy/CORS, con más riesgo de filtración de datos. El único servicio web publica la UI compilada y la API bajo una misma URL, con TLS administrado por Render. `frontend/nginx.conf`, los Dockerfiles existentes y `compose.yaml` permanecen intactos para desarrollo local.

Verificación oficial: [Render Free](https://render.com/docs/free), [Blueprints](https://render.com/docs/blueprint-spec), [Docker](https://render.com/docs/docker).

## 1. Abrir Render y conectar GitHub

1. Crear cuenta desde [dashboard.render.com](https://dashboard.render.com) con el mecanismo gratuito disponible; las verificaciones/condiciones de alta son decididas por Render. No contratar planes ni agregar recursos pagos.
2. Autorizar el repositorio `MariaBarros02/gestion_abonos_iglesias` a la aplicación GitHub de Render.
3. Entrar en **New → Blueprint**, elegir el repositorio, rama **main** y archivo `render.yaml`.
4. Revisar antes de confirmar que SOLO existen `gestion-abonos-web` (**Web Service Free**) y `gestion-abonos-db` (**Postgres Free**). Si Render solicita un servicio de pago, cancelar y revisar la configuración.
5. Elegir región **Virginia** en ambos. PostgreSQL 17, base `abonos`, usuario `abonos_app`; estos valores no se cambian después de crear la base.
6. Render proporciona el subdominio HTTPS del servicio `https://gestion-abonos-web.onrender.com` **si está disponible**. Consultar el URL exacto del panel: los nombres pueden variar.

`render.yaml` define `runtime: docker`, `dockerfilePath: ./Dockerfile.render`, `dockerContext: .`, `branch: main`, `plan: free`, `healthCheckPath: /api/ready`; DB `plan: free`, `postgresMajorVersion: "17"` y `DATABASE_URL` mediante `fromDatabase.connectionString`. No tiene Static Site, disk, worker ni cron.

## 2. Variables reales del proyecto

El Blueprint declara las variables que necesita para una demostración cerrada:

| Variable | Valor en Render QA | Origen |
|---|---|---|
| `DATABASE_URL` | URL interna generada | `fromDatabase: gestion-abonos-db` |
| `PORT` | Automática de Render | plataforma |
| `RENDER_EXTERNAL_HOSTNAME` | Automática | plataforma |
| `APP_BASE_URL` | Derivada de `https://` + `RENDER_EXTERNAL_HOSTNAME` | contenedor al arrancar |
| `APP_ENV` | `qa` | Blueprint |
| `APP_TIMEZONE` | `America/Bogota` | Blueprint |
| `EMAIL_PROVIDER` | `disabled` | Blueprint |
| `CAPTCHA_PROVIDER` | `cloudflare_turnstile` | Blueprint |
| `CAPTCHA_ENABLED` | `false` | Blueprint, QA cerrada |
| `PUBLIC_QUERY_ENABLED` | `false` | Blueprint |
| `PUBLIC_QUERY_PRIVACY_APPROVED` | `false` | Blueprint |
| `PUBLIC_QUERY_SECURITY_APPROVED` | `false` | Blueprint |
| `PUBLIC_MINOR_FINANCIAL_QUERY_ENABLED` | `false` | Blueprint |
| `MINOR_AUTHORIZATION_APPROVED` | `false` | Blueprint |
| `DATA_RETENTION_POLICY_APPROVED` | `false` | Blueprint |
| `DATA_RETENTION_PURGE_ENABLED` | `false` | Blueprint |

Variables opcionales disponibles en `.env.example`: `BREVO_API_URL`, `BREVO_API_KEY`, `EMAIL_FROM`, `EMAIL_FROM_NAME`, `EMAIL_REPLY_TO`, `EMAIL_TEST_RECIPIENT`, `CAPTCHA_SITE_KEY`, `CAPTCHA_SECRET_KEY`, `CAPTCHA_ALLOWED_HOSTS`, `CAPTCHA_VERIFY_URL`, `INVITATION_TOKEN_TTL_HOURS`, `PASSWORD_RESET_TOKEN_TTL_MINUTES`, `MINOR_AGE_LIMIT`. No subir valores reales a GitHub. Las variables `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD_FILE` siguen vigentes **exclusivamente para Compose** cuando `DATABASE_URL` no está definida.

No es necesario `VITE_API_URL`: el frontend usa rutas relativas `/api/...` y en Render la API comparte origen. No se activa CORS de terceros. El backend valida cookies seguras, CSRF, credenciales y autorización como antes. Solo `APP_ENV=qa`, con consulta financiera pública deshabilitada, para pruebas sin información real. `APP_ENV=production` no hace seguro el prototipo por sí solo.

## 3. Construcción y arranque del contenedor

`Dockerfile.render` es **nuevo** y no modifica los Dockerfiles locales: primero `npm ci && npm run build` del frontend, después instala Python desde `backend/requirements.txt` con hashes y copia la PWA a `/app/frontend-dist`. Un solo Uvicorn atiende `0.0.0.0:${PORT:-10000}`. No se ejecuta Nginx ni se requiere disco persistente.

El `CMD` ejecuta `python /app/scripts/render_migrate.py` y **solo si termina con éxito** arranca FastAPI. `/api/health` indica proceso operativo; `/api/ready` verifica una conexión SQL real y es el health check del Blueprint. Tras suspenderse o reiniciarse, el servicio reconecta desde `DATABASE_URL`; el backend responde 503 si PostgreSQL está indisponible. No usar pings artificiales para mantener despierto Render.

### Migraciones

El migrador:

- Aplica en orden `database/20-schema-v1.sql`, `database/30-public-portal.sql` y todas las `database/migrations/NNN-*.sql` a una **BD vacía**.
- Usa bloqueo advisory de sesión, transacción por archivo y tabla `public.abonos_migracion_render` con SHA-256 para no reaplicar archivos.
- Detecta SQL ya aplicado con checksum diferente y **aborta** (nunca retrocede ni reescribe migraciones).
- Omite **solo** el `REVOKE CONNECT, TEMP ON DATABASE postgres` en el bootstrap Render: el rol de la BD administrada no es dueño de la base `postgres`.
- Nunca ejecuta `limpiar_bd.sql`, `TRUNCATE`, seeds de tests, `DROP` ni scripts de limpieza.
- Para bases existentes o migraciones manuales previas **no** existe adopción automática segura: hacer respaldo, comparar estructura/checksums y planificar una migración manual antes del despliegue.

**Límite de privilegios importante:** el prototipo de Render utiliza el usuario `abonos_app` como propietario del esquema y de las funciones `SECURITY DEFINER`. En Compose local existen roles de administración y aplicación separados. En Render Free, no se asume acceso de superusuario ni se intentan crear roles por la fuerza. Esta simplificación reduce aislamiento SQL entre el proceso web y la base de datos; **no desplegar datos sensibles reales bajo esta configuración**. Para producción se requiere un administrador/propietario de migraciones distinto del usuario de ejecución, más revisión de permisos y de acceso por función.

### Prueba local del contenedor Render

Desde la raíz del repositorio:

```bash
docker build -f Dockerfile.render -t gestion-abonos-render .
# Debe existir una BD de prueba compatible. NO apuntar a una base con datos reales.
docker run --rm -p 10000:10000 -e PORT=10000 \
  -e APP_ENV=qa -e APP_BASE_URL=http://localhost:10000 \
  -e DATABASE_URL="$DATABASE_URL" gestion-abonos-render
```

**Nota:** `Settings` valida HTTPS en QA. Para probar con localhost HTTP, usa `APP_ENV=development` en la ejecución local de este comando; en Render mantener `qa` y HTTPS. El nombre del host de PostgreSQL debe ser accesible desde la red del contenedor.

## 4. Inicializar la institución y cuentas

La migración crea estructura, **no datos ficticios ni contraseñas predefinidas**. Para acceder como técnico y pastoral, ejecutar el asistente local `scripts/render_bootstrap.py` **una sola vez** contra una BD de pruebas recién inicializada. Solicita nombre real de la iglesia y datos de quienes gestionarán ambas cuentas; utiliza `scrypt-v1` compatible con el backend. No almacena contraseñas en el repositorio.

1. En PostgreSQL Render → **Connections**, copiar **External Database URL** (no publicar esta URL). Si `ipAllowList: []` impide acceso externo, agregar temporalmente **solo tu IP pública** en Render Dashboard → Networking / Inbound IP Rules; eliminar esa regla al terminar.
2. En un equipo local con Python 3.12 y acceso a Internet, instalar la dependencia `python -m pip install "psycopg[binary]==3.3.9"` (no modifica dependencias del servidor).
3. En PowerShell:

```powershell
$env:DATABASE_URL = Read-Host "URL externa PostgreSQL Render (no compartir)"
python .\scripts\render_bootstrap.py
Remove-Item Env:DATABASE_URL
```

4. Probar inicio de sesión en `https://<subdominio-exacto>.onrender.com/admin`. La primera sección administrativa continuará siendo Dashboard según el rol.
5. Crear usuarios adicionales usando las funcionalidades de administración existentes y políticas aprobadas. No ejecutar `tests/admin-fixtures.sql` fuera de QA controlada.

## 5. Restauración y backups

PostgreSQL Free tiene **1 GB de almacenamiento, vence a los 30 días y carece del mismo nivel de respaldo administrado que los planes pagos**. Mantén copias fuera de Render y cifradas, con acceso restringido. En una máquina con `pg_dump` y `pg_restore` compatibles con PostgreSQL 17:

```bash
# Exportar desde una base de origen autorizada (nunca hacia GitHub).
pg_dump --format=custom --no-owner --no-acl --file=abonos-respaldo.dump "$SOURCE_DATABASE_URL"
# Restaurar SOLO sobre una base de destino vacía y autorizada.
pg_restore --no-owner --no-acl --single-transaction --exit-on-error --dbname="$TARGET_DATABASE_URL" abonos-respaldo.dump
```

La restauración no se mezcla automáticamente con el migrador de arranque: si se restaura un dump anterior sin la tabla `abonos_migracion_render`, el migrador rechazará la coexistencia de objetos previos. **Antes de iniciar el Web Service restaurado** revisar schema, marcar migraciones aplicadas tras verificación y ejecutar solo las posteriores. Evitar la base en uso. Nunca restaurar backups con datos reales a un demo público.

**Vencimiento a los 30 días:** generar y verificar un respaldo **antes de la expiración**, crear otro PostgreSQL Free cuando la plataforma lo permita (solo uno simultáneo por workspace), ajustar `DATABASE_URL` de la aplicación y restaurar en BD vacía. Si no puede coexistir una segunda base Free, eliminar la anterior **solo después de verificar que el respaldo es recuperable**. Render puede ofrecer un periodo de gracia para pasar a un plan pago, pero no garantiza recuperación sin pagar. No anunciar continuidad permanente de datos.

## 6. CAPTCHA y correo

- Cloudflare Turnstile requiere sitio y clave secreta **reales** configurados para el subdominio exacto de Render, `CAPTCHA_SITE_KEY`, `CAPTCHA_SECRET_KEY`, `CAPTCHA_ALLOWED_HOSTS`, `CAPTCHA_ENABLED=true`. Guardar secretos **solo** en Render → Environment. En QA, el valor por defecto `false` deja deshabilitadas las operaciones que requieren CAPTCHA; no usar claves de prueba públicas en HTTPS.
- RF-048/049 **permanecen deshabilitados** con `PUBLIC_QUERY_ENABLED=false`; no se pueden activar sin validación formal de privacidad y seguridad. No desactivar controles para forzar su funcionamiento.
- Render Free bloquea SMTP saliente (puertos 25/465/587). El proyecto ya soporta el proveedor **Brevo vía API HTTPS** y `EMAIL_PROVIDER=disabled`. Para pruebas reales con cuenta propia opcional: configurar `EMAIL_PROVIDER=brevo`, `BREVO_API_KEY`, `EMAIL_FROM`, `EMAIL_TEST_RECIPIENT` (obligatorio en QA). No hay costos obligatorios pero pueden existir límites y requisitos del proveedor. Sin proveedor, no hay envío real ni se debe afirmar que invitaciones/recuperación fueron entregadas.

## 7. Imágenes, PWA y procesos temporales

- **Logo:** `iglesia.instancia.logo_binario BYTEA` con MIME en base de datos.
- **Eventos y recaudos:** datos de imagen validados (PNG/JPEG/WebP, máximo 1 MB) y guardados en campos del esquema; no se depende del disco efímero Render. La imagen base64 cuesta más almacenamiento que BYTEA, por lo que vigilar el límite 1 GB. La conversión general de imágenes es una optimización futura que exige migración verificada.
- **Excel/importaciones:** procesan cargas sin persistir archivos en el sistema de archivos del contenedor; evitar almacenar temporales en `/app`. Los límites actuales de la API siguen vigentes.
- **PWA:** `/manifest.webmanifest`, `/sw.js`, iconos y `/offline.html` se sirven del mismo HTTPS. El aviso de instalación aparece solo en Inicio y la opción permanente está integrada en el footer. El service worker nunca precarga ni cachea respuestas `/api/` ni páginas financieras.
- **Tiempos:** las vistas y funciones SQL usan reloj de PostgreSQL (`statement_timestamp()`, `clock_timestamp()`, `now()`) para vigencia de códigos/cupos y condiciones de precios. La conciliación de precios periódica se reanuda cuando el backend despierta; no ejecuta procesos durante el sueño. Verificar específicamente ajustes financieros y reservas al reactivar el servicio antes de darlo por apto para uso real.

## 8. Verificación tras desplegar

Comprobar, con el URL real de Render:

```bash
curl -i https://<subdominio>.onrender.com/api/health
curl -i https://<subdominio>.onrender.com/api/ready
curl -I https://<subdominio>.onrender.com/
curl -I https://<subdominio>.onrender.com/admin
curl -I https://<subdominio>.onrender.com/manifest.webmanifest
curl -I https://<subdominio>.onrender.com/sw.js
```

Comprobar manualmente Inicio, navegación, login, integrantes, autorregistro, eventos, recaudos, abonos, importaciones, Dashboard, reportes, exportaciones Excel, portal financiero deshabilitado, PWA móvil/desktop y responsive. Revisar cookies **Secure, HttpOnly, SameSite**, protección CSRF, CAPTCHA con claves reales y que la caché PWA no contenga respuestas privadas.

Tras dormir 15 minutos, una nueva solicitud puede tardar ~1 minuto en encender el servidor; si la página muestra 503, revisar `/api/ready`, logs y conexión interna PostgreSQL. Nunca emitir mensajes de éxito sobre correos deshabilitados.

## 9. Problemas frecuentes

| Síntoma | Causa probable / acción |
|---|---|
| `DATABASE_URL` ausente | Verificar vínculo `fromDatabase.connectionString` y que DB esté disponible |
| Error `role "abonos_app" does not exist` | El usuario configurado en Render debe ser exactamente `abonos_app` |
| Migración rechazada por permisos | No asumir superusuario; revisar en logs SQL y versión. No cambiar propietario ni saltar controles sin revisar |
| Función o tabla ausente | Revisar logs de migración y `public.abonos_migracion_render`; no ejecutar scripts de limpieza |
| Inicio de sesión no funciona | Confirmar cuentas iniciales, contraseña scrypt, cookies SameSite y mismo dominio |
| 403/CSRF | Frontend y API deben estar bajo la misma URL; no desplegar frontend estático separado |
| 404 en `/admin` | Verificar inclusión de `render_static.py` y `RENDER_SERVE_FRONTEND=true` |
| Correos no llegan | `EMAIL_PROVIDER=disabled` por defecto; SMTP no permitido |
| Error CAPTCHA | Configurar clave real de Turnstile para el hostname HTTPS |
| Error `database has expired` | Restaurar respaldo verificado en una nueva BD autorizada; nunca conservar datos sensibles en GitHub |
| Imágenes no visibles | Confirmar tipos soportados y columnas de PostgreSQL, no buscar en disco local |
| 502/503 tras inactividad | Render Free se suspende; comprobar logs, límites y estado del servicio |

## 10. Comandos de revisión y compatibilidad Compose

```bash
# Entorno local existente (sin cambios)
docker compose up -d --build
docker compose ps
# Comprobaciones estáticas sin servidor remoto:
python -m compileall -q backend/app scripts/render_migrate.py scripts/render_bootstrap.py
cd frontend && npm ci && npm run build
```

Ni el repositorio ni la documentación despliegan recursos externos por sí solos. Render puede modificar sus límites y condiciones; confirmar su plan Free antes de pulsar **Apply**. No usar datos personales ni financieros reales para pruebas.
