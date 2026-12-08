# Interfaz del mockup anexo

Referencia: `docs/mockups/Mockups_iglesia_v1.html`. El prototipo es una guía visual y contiene datos simulados; la aplicación Vue consulta la API y conserva los permisos y estados reales del servidor.

La nueva base visual usa el fondo gris azulado, la barra blanca, el menú lateral azul profundo, tarjetas blancas y acciones verde azulado del mockup. En pantallas pequeñas, el menú pasa a una fila desplazable. El portal mantiene las listas públicas y los controles de idioma; la administración agrupa el acceso, integrantes, autorizaciones y herramientas por rol.

| Pantalla del mockup | Vista funcional | Estado |
| --- | --- | --- |
| Portal público | `frontend/src/App.vue` | Datos publicados por la API |
| Usuarios, integrantes y códigos | `frontend/src/AdminAccess.vue` y paneles Vue | Operaciones implementadas según `docs/trazabilidad.md` |
| Eventos, recaudos, abonos e importaciones | Mockup de referencia | Pendientes de implementación funcional; nunca se muestran como operaciones reales |

La estructura visual está en `frontend/src/style.css`; la navegación de administración en `frontend/src/AdminAccess.vue`. Las etiquetas reutilizan `frontend/src/i18n.js`. Las zonas sensibles son inaccesibles sin sesión; el backend conserva la autorización por rol y la protección de origen.

Verificación local: `docker compose up -d --build --wait`, abrir `http://localhost:3000`, probar navegación y cambio de idioma, y acceder a `/?view=admin` con un usuario de prueba. Ejecutar `./scripts/smoke-test.sh` y `npm test` desde `tests/browser` con la aplicación levantada. Revisar visualmente anchuras de 390, 800 y 1440 píxeles, foco de teclado y estados de carga. Las pruebas con Docker requieren un host con Docker Compose.
