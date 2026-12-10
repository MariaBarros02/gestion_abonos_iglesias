BEGIN;
SELECT pg_advisory_xact_lock(87102);

CREATE OR REPLACE VIEW portal.eventos AS
SELECT e.id, e.nombre, e.descripcion, e.inicio, e.fin,
       e.recaudo_id IS NOT NULL AS es_de_pago,
       CASE WHEN r.estado = 'activo' THEN
           CASE r.modalidad
               WHEN 'fijo' THEN r.precio
               WHEN 'escalonado' THEN (
                   SELECT v.precio FROM iglesia.etapa_version v
                   WHERE v.recaudo_id = r.id
                     AND v.periodo @> statement_timestamp()
                     AND v.version_vigencia @> statement_timestamp()
               )
           END
       END AS precio_publico,
       e.autoinscripcion AND e.inscripcion_inicio <= statement_timestamp()
           AND e.inscripcion_fin > statement_timestamp() AS inscripcion_abierta,
       e.imagen IS NOT NULL AS tiene_imagen
FROM iglesia.evento e
LEFT JOIN iglesia.recaudo r ON r.id = e.recaudo_id
WHERE e.publico AND e.publicado AND e.estado = 'activo' AND e.fin > statement_timestamp();

COMMIT;
