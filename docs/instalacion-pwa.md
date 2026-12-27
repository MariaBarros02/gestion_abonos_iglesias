# Instalación de la PWA — Gestión de Abonos Iglesias

La PWA **se instala desde el navegador** y utiliza el mismo proyecto Vue/FastAPI/PostgreSQL. No requiere generar un APK, instalar desde una tienda ni distribuir credenciales. El proyecto fuente también puede descargarse desde GitHub (`Code > Download ZIP`), pero el ZIP de código **no** es una aplicación Android instalable.

## Requisitos

1. Publicar frontend y backend mediante el despliegue habitual (`docker compose up -d --build`) y configurar un dominio con **HTTPS válido**. `localhost` sirve únicamente para desarrollo. Un host HTTP remoto normalmente no permite registrar el service worker ni ofrecer instalación.
2. Comprobar que sirven correctamente `/`, `/manifest.webmanifest`, `/icon-192.png`, `/icon-512.png`, `/sw.js` y `/offline.html`.
3. En el portal, pulsar **Instalar aplicación**. En Android con Chrome/Edge se usa el aviso de instalación del navegador si está disponible. En iPhone/iPad, abrir el sitio en Safari, tocar **Compartir** y elegir **Añadir a pantalla de inicio**.
4. La aplicación aparecerá con su icono en la pantalla de inicio; se abrirá en modo independiente (*standalone*).
5. El idioma y el color del navegador se sincronizan con la configuración del portal cuando esté disponible.

## Seguridad / conectividad

- Los datos de integrantes, sesiones, movimientos, API, informes y consultas financieras **nunca se precargan ni se guardan** mediante el service worker.
- En modo sin conexión se muestra exclusivamente una página de aviso local. Es necesario recuperar internet para consultar el historial y autenticarse.
- La instalación **no activa** RF-048/RF-049, que sigue dependiendo de `PUBLIC_QUERY_ENABLED` y las aprobaciones previas de seguridad y privacidad.
- El enlace de instalación sólo aparece en contextos seguros compatibles y se oculta al detectar que ya está instalada.
- Actualizaciones: al cargar una versión nueva, el navegador actualiza los activos públicos; no debe conservarse información sensible en caché.

## Validación

- `cd frontend && npm ci && npm run build`.
- Iniciar la aplicación y ejecutar `cd tests/browser && npm ci && npx playwright test pwa-install-mobile.spec.js`.
- Revisar en Chrome DevTools, pestaña *Application* → Manifest, Service Workers y Cache Storage: se espera caché sólo para `offline.html`, `offline-en.html` y `offline.css`.
- Verificar móvil Android, Safari iOS, escritorio, rotación, navegación por teclado y el comportamiento de instalación.
- Confirmar que la instalación de PWA funciona sobre HTTPS real: esto no se demuestra sólo con una compilación o pruebas simuladas.

