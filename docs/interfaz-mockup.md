# Interfaz del mockup anexo

Referencia: `docs/mockups/Mockups_iglesia_v1.html`. El prototipo es una guía visual y contiene datos simulados; la aplicación Vue consulta la API y conserva los permisos y estados reales del servidor.

La nueva base visual usa el fondo gris azulado, la barra blanca, el menú lateral azul profundo, tarjetas blancas y acciones verde azulado del mockup. En pantallas pequeñas, el menú pasa a una fila desplazable. El portal mantiene las listas públicas y los controles de idioma; la administración agrupa el acceso, integrantes, autorizaciones y herramientas por rol. El encabezado ofrece inicio o cierre de sesión. El lateral muestra la identidad, el rol y el cambio de contraseña. Las páginas de administración no incluyen una tarjeta de «Sesión iniciada».

Cada opción del menú tiene una ruta propia y admite recarga, enlace directo y navegación Atrás/Adelante. Las rutas técnicas son `/admin/tecnico/configuracion`, `/admin/tecnico/acceso-pastoral`, `/admin/tecnico/infraestructura` y `/admin/tecnico/respaldos`. Pastoral dispone de `/admin/pastoral/{eventos,politicas-privacidad,usuarios,institucion,codigos,auditoria}`; la página de eventos gestiona también los recaudos. La antigua ruta `/admin/pastoral/recaudos` redirige a eventos. Integrantes y autorizaciones se encuentran en `/admin/integrantes` y `/admin/menores`. La ruta `/admin` y el enlace histórico `/?view=admin` conservan el acceso al formulario de inicio y redirigen después a la primera página permitida para el rol. Un usuario sin sesión ve el formulario en cualquier enlace profundo. El backend sigue validando los permisos en cada petición API.

El menú técnico contiene únicamente enlaces a Acceso pastoral, Configuración regional, Infraestructura, Respaldos y Documentación API. El enlace al portal público permanece en el encabezado. No se repiten las opciones de navegación dentro de la página, ni se muestran migas de pan, encabezados de área o títulos técnicos que dupliquen el menú lateral. La pantalla de inicio de sesión conserva su propio título cuando no hay una sesión activa.

| Pantalla del mockup | Vista funcional | Estado |
| --- | --- | --- |
| Portal público | `frontend/src/App.vue` | Datos publicados por la API |
| Usuarios, integrantes y códigos | `frontend/src/AdminAccess.vue` y paneles Vue | Operaciones implementadas según `docs/trazabilidad.md` |
| Eventos, recaudos, abonos e importaciones | Mockup de referencia | Pendientes de implementación funcional; nunca se muestran como operaciones reales |

La estructura visual está en `frontend/src/style.css`; las rutas se definen en `frontend/src/adminRoutes.js` y la navegación en `frontend/src/AdminAccess.vue`. Las etiquetas reutilizan `frontend/src/i18n.js`. Las zonas sensibles son inaccesibles sin sesión; el backend conserva la autorización por rol y la protección de origen.

Verificación local: `docker compose up -d --build --wait`, abrir `http://localhost:3000`, probar navegación y cambio de idioma, y acceder a `/?view=admin` con un usuario de prueba. Ejecutar `./scripts/smoke-test.sh` y `npm test` desde `tests/browser` con la aplicación levantada. Revisar visualmente anchuras de 390, 800 y 1440 píxeles, foco de teclado y estados de carga. Las pruebas con Docker requieren un host con Docker Compose.
