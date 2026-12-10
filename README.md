# Gestión de abonos

Aplicación web para la gestión de una iglesia, con un portal público y una base PWA. El desarrollo incluye portal público, interfaz ES/EN, administración de cuentas, perfiles Pastoral y Técnico, integrantes, consentimiento, y códigos de autorregistro. La matriz de trazabilidad muestra los módulos pendientes.

## Arranque local

### Windows con Docker Desktop

Inicia Docker Desktop en modo **contenedores Linux**. En PowerShell de Windows o en la terminal de Visual Studio Code:

```powershell
git clone https://github.com/MariaBarros02/gestion_abonos_iglesias.git
cd gestion_abonos_iglesias
code .
.\scripts\start-windows.ps1
docker ps
```

Si ya clonaste el proyecto, omite `git clone` y `cd`. Se necesitan Git, Docker Desktop con Compose v2 y PowerShell 5.1 o superior; Python 3.12+ en Windows para aprovisionar la primera cuenta. El script genera `.env` si aún no existe, valida sus secretos, los entrega a Compose solo durante el arranque y levanta Mailpit en `http://localhost:8025`. No borra el volumen ni sustituye una configuración existente. Comprueba `http://localhost:3000/api/ready` y muestra las direcciones de la aplicación y Swagger UI. Si PowerShell bloquea el script, ejecuta `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\start-windows.ps1`; la política se limita a ese proceso.

Para comprobar `.env` sin iniciar Docker: `.\scripts\start-windows.ps1 -ValidateOnly`. Para detener el entorno: `.\scripts\start-windows.ps1 -Detener` (agrega `-Correo Brevo` si arrancaste de ese modo). El volumen PostgreSQL se conserva. Reinicia con el mismo script después de editar código. Si usas un puerto distinto, establece `ABONOS_PORT` en `.env`.

### Envío real desde Windows mediante Brevo

Brevo se integra por HTTPS (`POST /v3/smtp/email`) y se usa únicamente para invitaciones y recuperación. Elige y verifica el dominio y el remitente en Brevo, y añade estas variables a tu `.env` local; nunca publiques ese archivo ni la clave:

```dotenv
APP_ENV=development
APP_BASE_URL=http://localhost:3000
BREVO_API_KEY=REEMPLAZAR_EN_EL_ARCHIVO_LOCAL
EMAIL_FROM=remitente@tu-dominio-verificado.example
EMAIL_TEST_RECIPIENT=buzon-autorizado@tu-dominio.example
```

Sustituye los ejemplos por direcciones reales verificadas y ejecuta `.\scripts\start-windows.ps1 -Correo Brevo`. El script exige un destinatario de prueba en desarrollo y QA; el backend impide enviar a otros buzones. Para la prueba local sin servicios externos, usa el modo predeterminado Mailpit. Las claves de Turnstile (`CAPTCHA_SITE_KEY`, `CAPTCHA_SECRET_KEY`, `CAPTCHA_ENABLED=true`) son independientes y se configuran en `.env` cuando exista una cuenta de prueba autorizada. La consulta financiera pública continúa deshabilitada hasta su evaluación de privacidad.

### Probar el autorregistro en localhost

El formulario solo se habilita cuando Pastoral publicó una política de privacidad vigente y Turnstile está configurado. Para probarlo localmente, publica la política en **Pastoral → Política de privacidad** y añade a tu `.env` las [claves públicas de prueba de Cloudflare](https://developers.cloudflare.com/turnstile/troubleshooting/testing/):

```dotenv
APP_ENV=development
APP_BASE_URL=http://localhost:3000
CAPTCHA_ENABLED=true
CAPTCHA_SITE_KEY=1x00000000000000000000AA
CAPTCHA_SECRET_KEY=1x0000000000000000000000000000000AA
CAPTCHA_ALLOWED_HOSTS=localhost,127.0.0.1
```

Reinicia con `.\scripts\start-windows.ps1`. En **Pastoral → Códigos**, genera un código con destino **Autorregistro de integrantes**, copia el enlace y ábrelo. Las claves de prueba solo se aceptan juntas en desarrollo local; para un dominio real configura las credenciales propias de Turnstile. El backend sigue consultando Siteverify en cada envío y valida estrictamente el dominio y la acción con credenciales reales.

Los códigos nuevos tienen entre 6 y 32 letras mayúsculas o números. Pastoral puede escribir uno o generarlo aleatoriamente con una longitud elegida en ese intervalo y consultar de nuevo su texto, enlace y QR desde la lista mientras conserve acceso a la cuenta. Los códigos anteriores a la migración `019` solo se guardaron como hash: siguen siendo válidos, pero su texto original no se puede reconstruir. Trata los enlaces y las copias de seguridad como material confidencial.

### Linux o WSL

Desde la raíz del repositorio, con Bash, Docker Engine, Docker Compose v2 y OpenSSL:

```bash
./scripts/init-dev-env.sh
export POSTGRES_ADMIN_PASSWORD="$(sed -n 's/^POSTGRES_ADMIN_PASSWORD=//p' .env)"
export POSTGRES_APP_PASSWORD="$(sed -n 's/^POSTGRES_APP_PASSWORD=//p' .env)"
docker compose up -d --build --wait
docker compose ps
```

Esas dos variables deben estar exportadas en cada terminal desde la que se invoque Compose porque sus secretos usan `environment:`; no imprimas su valor ni compartas `.env`. En Windows, utiliza `start-windows.ps1`, que los carga y restaura automáticamente. Abre `http://localhost:3000/` desde el equipo que ejecuta Docker. El portal muestra estados vacíos en una instalación nueva. El esquema inicia sin datos institucionales. Para probar publicaciones, ejecuta la suite de integración, que carga datos ficticios en un proyecto desechable.

```bash
curl --fail --silent http://127.0.0.1:3000/api/health
curl --fail --silent http://127.0.0.1:3000/api/ready
curl --fail --silent http://127.0.0.1:3000/api/v1/public/eventos
```

- `/api/health` comprueba que FastAPI responde. `/api/ready` ejecuta una consulta autenticada en PostgreSQL.
- `/api/docs` muestra Swagger UI y `/api/openapi.json` describe los contratos del API. Swagger UI carga recursos de jsDelivr y requiere acceso a ese dominio. El portal usa `GET /api/v1/public/iglesia`, `GET /api/v1/public/eventos` y `GET /api/v1/public/recaudos`.
- `docker compose logs db backend frontend` muestra los errores de arranque. Tras editar código, vuelve a ejecutar `docker compose up -d --build --wait`.
- `docker compose down` detiene el entorno y conserva el volumen de PostgreSQL. Los SQL de inicialización se ejecutan al crear el volumen. `migrate` aplica las migraciones antes de iniciar FastAPI, mediante un socket Unix compartido exclusivamente con `db` y autenticación local `peer`.
- Si falla el arranque, `docker compose logs --tail 40 migrate` muestra el detalle de la migración. Si el error aparece en `backend`, revisa `docker compose logs --tail 40 backend` y conserva el `.env` asociado al volumen existente.
- Para cambiar de puerto, configura `ABONOS_PORT` en `.env`.
- Si Docker muestra `failed to execute bake`, ejecuta `docker compose --progress plain build` para ver el detalle de la compilación.
- `.env` contiene credenciales locales generadas para la instancia. Consérvalo junto con la configuración del volumen.

### Recuperar el acceso del backend a PostgreSQL

Si `docker compose logs --tail 35 db` muestra `password authentication failed for user "abonos_app"` en Windows, ejecuta `./scripts/start-windows.ps1` desde PowerShell con la versión actualizada del script. Este recrea `db` y `backend` con el mismo secreto de `.env`, sincroniza la contraseña de `abonos_app` y conserva el volumen. Sincronizar el rol desde un contenedor `db` antiguo sin recrearlo puede volver a aplicar una contraseña obsoleta.

En Linux o WSL, exporta las dos contraseñas de `.env` al entorno de Compose y ejecuta:

```bash
docker compose up -d --build --force-recreate --wait db
docker compose exec -T -u postgres db abonos-sync-app-password
docker compose up -d --build --force-recreate --no-deps backend
docker compose up -d --build --wait
```

El comando usa `POSTGRES_APP_PASSWORD` desde el secreto montado en `db` y actualiza únicamente la contraseña del rol `abonos_app`. `psql` cifra la contraseña antes de enviar la actualización por el socket local. Compose recrea los contenedores para renovar los secretos montados y reiniciar los chequeos de salud. El volumen y los datos se conservan.

### Compilación con una CA adicional

Las imágenes base aportan los certificados de confianza para el arranque habitual. Si tu red usa un proxy HTTPS con una CA adicional, señala el bundle PEM de confianza con `ABONOS_BUILD_CA_BUNDLE` en `.env` o en la terminal. Usa la ruta del archivo en el sistema que ejecuta el cliente Docker, por ejemplo `C:/certificados/ca-bundle.pem` en PowerShell o `/etc/ssl/certs/ca-certificates.crt` en un entorno Linux que ya incluye la CA del proxy. Compila con la configuración adicional:

```bash
docker compose -f compose.yaml -f compose.ca.yaml up -d --build --wait
```

El bundle se monta como secreto de compilación. La verificación TLS sigue habilitada.

## Primer acceso administrativo

En una instalación nueva, aprovisiona al primer **Técnico** desde una terminal interactiva con Docker y Python 3. El comando solicita la contraseña sin mostrarla y registra la operación en auditoría.

```bash
python3 scripts/crear-cuenta-inicial.py
```

En Windows, ejecuta el equivalente en PowerShell.

```powershell
py -3 .\scripts\crear-cuenta-inicial.py
```

Abre **Acceso administrativo** en `http://localhost:3000/admin` e inicia sesión con el Técnico. El enlace histórico `/?view=admin` permanece disponible. Cada sección administrativa tiene una URL propia, por ejemplo `/admin/tecnico/respaldos`; los enlaces directos solicitan inicio de sesión cuando es necesario.

- **Técnico** abre **Administración técnica → Acceso pastoral → Crear administrador pastoral**. El formulario puede registrar a una persona nueva o vincular una existente por documento. Usa **Enviar invitación** y revisa las invitaciones pendientes para reenviar el enlace si hace falta. La cuenta se activa cuando su titular establece la contraseña desde el enlace recibido. De forma predeterminada, el enlace vence en 48 horas. El Técnico también configura la instancia, recupera o desactiva al último Pastoral y revisa los respaldos.
- **Pastoral** usa **Usuarios → Invitar operador** para crear cuentas de Operador vinculadas a personas registradas. Administra la institución, catálogos, privacidad, publicaciones, auditoría y códigos. Para registrar integrantes adultos, publica primero la política de privacidad y verifica los tipos documentales con el Técnico.
- **Operador** mantiene los integrantes y tramita las solicitudes de autorización de menores. La reactivación, el retiro de consentimiento y la exportación de integrantes corresponden a Pastoral.

En **Autorización de menores**, la versión de la política se selecciona automáticamente según la fecha y hora registradas; no se puede enviar una solicitud anterior a la primera publicación. La validación se realiza en un modal: para activar se confirman representación y autorización informada, y para rechazar se exige un motivo. La decisión, responsable y fecha quedan registrados sin solicitar declaraciones o constancias de texto libre.
Las solicitudes pendientes no tienen fecha límite de validación; se retiró el cálculo de vencimientos para revisión. El menú pastoral agrupa personas, institución y actividades y permite ocultar o mostrar la navegación.

La sesión administrativa dura hasta ocho horas o hasta su revocación. La excepción HTTP para la cookie se limita a localhost y otras direcciones de loopback. El acceso por enlace a recuperación e invitaciones usa Mailpit en desarrollo o Brevo en la instalación desplegada. Para recibir los correos en una prueba local, ejecuta `docker compose -f compose.yaml -f compose.mailpit.yaml up -d --build --wait` y abre el buzón en `http://localhost:8025`. El autorregistro requiere una política vigente y las claves de Turnstile del entorno. Configura `APP_BASE_URL` con la dirección desde la que se abrirán los enlaces generados.

Para actualizar una copia existente en Windows, ejecuta en PowerShell:

```powershell
git pull --ff-only origin main
docker compose up -d --build --wait
Invoke-RestMethod http://localhost:3000/api/ready
```

Compose utiliza el archivo `.env` y el volumen PostgreSQL de la instalación existente. El contenedor `migrate` debe quedar en estado `Exited (0)` al completar las migraciones.

## Idioma y formatos

El selector **Español / English** traduce la interfaz, incluyendo el portal, las pantallas administrativas y la PWA. Se puede abrir directamente con `/?lang=en`. El navegador guarda solo el idioma seleccionado. Los nombres, descripciones, horarios y textos institucionales se muestran como fueron publicados. Las fechas usan la zona horaria y los precios usan la moneda configuradas en la instancia.

## Rutas de administración

| Área | Archivos principales |
| --- | --- |
| Técnica | `backend/app/technical.py`, `backend/app/catalogs.py`, `frontend/src/TechnicalPanel.vue`, `frontend/src/CatalogManager.vue`, `database/migrations/009-administracion-tecnica.sql` |
| Institución | `backend/app/institution.py`, `backend/app/portal.py`, `frontend/src/InstitutionSettings.vue`, `database/migrations/010-configuracion-institucional.sql` |
| Usuarios | `backend/app/account_lifecycle.py`, `frontend/src/AccountManagement.vue`, `frontend/src/PastoralInvitation.vue`, `database/migrations/011-gestion-usuarios.sql`, `database/migrations/015-alta-pastoral.sql` |
| Integrantes | `backend/app/members.py`, `frontend/src/MembersPanel.vue`, `database/migrations/012-integrantes.sql` |
| Códigos y autorregistro | `backend/app/codes.py`, `backend/app/self_registration.py`, `frontend/src/CodesPanel.vue`, `frontend/src/SelfRegistration.vue`, `database/migrations/013-codigos.sql`, `database/migrations/014-autorregistro.sql` |

## Pruebas

Con Python 3 en el host, desde la raíz:

```bash
./scripts/smoke-test.sh
```

La prueba levanta otro proyecto Compose en un puerto efímero, comprueba la interfaz y el API, carga datos ficticios, verifica filtros y paginación, inspecciona los permisos SQL y comprueba sesión, revocación, autorización por rol, auditoría y versiones de política. También simula la caída y recuperación de la base de datos. Al terminar elimina el proyecto y volumen de prueba.

Para ejecutar la suite detrás de un proxy con CA adicional, exporta `ABONOS_BUILD_CA_BUNDLE` y `COMPOSE_FILE=compose.yaml:compose.ca.yaml` en Bash.

En Chromium, abre el portal, comprueba el manifiesto y que el service worker esté activado en **Application**, y recarga la raíz con la red en modo **Offline**. Debe aparecer la pantalla «Sin conexión». El navegador solo almacena esa pantalla y su CSS. Para una instalación fuera de `localhost`, sirve el portal mediante HTTPS.

Para incluir el acceso técnico, el formulario de alta pastoral, ES/EN y los códigos QR en las pruebas de navegador, desde Bash con Node.js:

```bash
(cd tests/browser && npm ci && npx playwright install chromium)
ABONOS_BROWSER_FIXTURES=1 ./scripts/smoke-test.sh
```

## Arquitectura y etapas

```mermaid
flowchart LR
    navegador[Navegador] -->|HTTP local| nginx[Nginx y Vue PWA]
    nginx -->|Red web /api| api[FastAPI]
    api -->|Red data interna| db[(PostgreSQL 17)]
```

FastAPI se organiza como monolito modular. La red `web` conecta Nginx y FastAPI. La red privada `data` conecta FastAPI y PostgreSQL. Solo se publica Nginx y, por defecto, en la interfaz de loopback. El proceso del API usa un rol SQL con lectura sobre vistas públicas y ejecución de rutinas que validan sesión y permisos. El proceso de migración aplica el esquema con una credencial independiente.

1. **Entregada:** infraestructura local, esquema inicial, portal de consulta, base ES/EN y pruebas de integración.
2. **Identidad y publicación:** sesión administrativa, publicación pastoral, auditoría de esas operaciones y versión de políticas disponibles. Incluye invitaciones, recuperación, gestión pastoral de usuarios, configuración institucional y el menú técnico. La entrega de correo real se verifica en el entorno de operación.
3. **Integrantes y eventos:** el registro manual y público, la autorización de menores y los códigos están disponibles con los controles descritos. Quedan la edición de eventos, las inscripciones, los cupos y las reservas.
4. **Recaudos y abonos:** compromisos, precios, ajustes, importaciones, reportes y portal del integrante. Añadir pruebas de idempotencia, integridad financiera y privacidad.
5. **Operación:** despliegue HTTPS, respaldos y restauración, observabilidad, accesibilidad y pruebas de carga.

El orden deriva de las dependencias entre módulos. La línea base adjunta deja las historias por priorizar y los criterios funcionales pendientes de aceptación.

## Archivos

Rutas relativas a la raíz del repositorio.

| Área | Archivos |
| --- | --- |
| Configuración | `compose.yaml`, `compose.ca.yaml`, `compose.mailpit.yaml`, `.env.example`, `.gitignore`, `.gitattributes` |
| PostgreSQL | `database/Dockerfile`, `database/10-app-role.sh`, `database/migrate.sh`, `database/sync-app-password.sh`, `database/20-schema-v1.sql`, `database/30-public-portal.sql`, `database/migrations/001-identidad-localizacion.sql`, `database/migrations/002-publicacion-auditoria.sql`, `database/migrations/003-precio-publico.sql`, `database/migrations/004-politicas-privacidad.sql`, `database/migrations/005-integridad-inscripciones.sql`, `database/migrations/006-correos-cuentas.sql`, `database/migrations/007-validacion-menores.sql`, `database/migrations/008-fecha-recepcion.sql` |
| FastAPI | `backend/Dockerfile`, `backend/.dockerignore`, `backend/requirements.in`, `backend/requirements.txt`, `backend/app/main.py`, `backend/app/portal.py`, `backend/app/auth.py`, `backend/app/passwords.py`, `backend/app/administration.py`, `backend/app/settings.py`, `backend/app/account_lifecycle.py`, `backend/app/email_delivery.py`, `backend/app/captcha.py`, `backend/app/minors.py` |
| Vue y Nginx | `frontend/Dockerfile`, `frontend/.dockerignore`, `frontend/nginx.conf`, `frontend/index.html`, `frontend/vite.config.js`, `frontend/package.json`, `frontend/package-lock.json`, `frontend/src/App.vue`, `frontend/src/main.js`, `frontend/src/style.css`, `frontend/src/i18n.js`, `frontend/src/AdminAccess.vue`, `frontend/src/PastoralPanel.vue`, `frontend/src/PrivacyPolicy.vue`, `frontend/src/AccountLink.vue`, `frontend/src/AccountManagement.vue`, `frontend/src/MinorAuthorization.vue` |
| PWA | `frontend/public/manifest.webmanifest`, `frontend/public/manifest-en.webmanifest`, `frontend/public/sw.js`, `frontend/public/offline.html`, `frontend/public/offline-en.html`, `frontend/public/offline.css`, `frontend/public/icon-192.png`, `frontend/public/icon-512.png` |
| Aprovisionamiento y pruebas | `scripts/init-dev-env.sh`, `scripts/init-dev-env.ps1`, `scripts/crear-cuenta-inicial.py`, `scripts/smoke-test.sh`, `tests/portal-fixtures.sql`, `tests/portal-http.py`, `tests/admin-fixtures.sql`, `tests/admin-http.py`, `tests/integridad-inscripciones.sql`, `tests/fecha-recepcion.sql`, `tests/integraciones.py`, `scripts/test-complemento.sh`, `tests/complemento-http.py` |
| QA y CI | `.github/workflows/ci.yaml`, `tests/load/portal.js`, `tests/browser/package.json`, `tests/browser/package-lock.json`, `tests/browser/playwright.config.js`, `tests/browser/portal.spec.js` |
| Operación | `ops/nginx/gestion-abonos.conf.example`, `ops/backup/respaldo.sh`, `ops/backup/verificar-restauracion.sh`, `ops/backup/comprobar-recencia.py`, `ops/systemd/abonos-alerta@.service`, `ops/systemd/abonos-respaldo@.service`, `ops/systemd/abonos-respaldo-diario.timer`, `ops/systemd/abonos-respaldo-semanal.timer`, `ops/systemd/abonos-verificar-rpo.service`, `ops/systemd/abonos-verificar-rpo.timer` |
| Documentación | `README.md`, `docs/revision-diseno.md`, `docs/trazabilidad.md`, `docs/especificacion-complementaria.md`, `docs/operacion.md` |

Consulta [la matriz de los 73 requisitos](docs/trazabilidad.md), [la revisión de diseño](docs/revision-diseno.md) y [la correspondencia con el mockup](docs/interfaz-mockup.md) para ver el alcance verificado y los pendientes. El mockup anexo se conserva en `docs/mockups/Mockups_iglesia_v1.html` como referencia visual; sus acciones simuladas no sustituyen los endpoints reales.

Consulta también los [diagramas de diseño](docs/diagramas/README.md).

Consulta las [decisiones complementarias P120–P135](docs/especificacion-complementaria.md) y la [guía de operación por ambiente](docs/operacion.md).
