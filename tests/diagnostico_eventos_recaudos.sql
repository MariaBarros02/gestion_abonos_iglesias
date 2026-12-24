-- Diagnóstico de solo lectura; NO corrige, elimina ni crea información.
-- Ejecutar exclusivamente en una copia de desarrollo o en una sesión autorizada.
-- No incluye documentos, nombres de personas, correos ni otros datos personales.
-- "inscritos_activos" y "cupos_ocupados" son conceptos diferentes por diseño.
BEGIN READ ONLY;

WITH conteo AS (
  SELECT e.id AS evento_id, e.recaudo_id, e.capacidad,
    count(i.id) FILTER (WHERE i.estado='activa') AS inscritos_activos,
    count(i.id) FILTER (WHERE i.estado='activa' AND i.cupo='asegurado') AS asegurados,
    count(i.id) FILTER (WHERE i.estado='activa' AND i.cupo='temporal'
      AND i.vence > statement_timestamp()) AS temporales_vigentes,
    count(i.id) FILTER (WHERE i.estado='activa' AND i.cupo IN ('liberado','sin_asegurar')
      OR (i.estado='activa' AND i.cupo='temporal' AND i.vence<=statement_timestamp()))
      AS activos_sin_cupo_ocupado,
    count(i.id) FILTER (WHERE i.estado <> 'activa') AS inscripciones_historicas,
    count(pa.id) FILTER (WHERE i.estado='activa' AND pa.estado='activo')
      AS participantes_activos_vinculados,
    count(i.id) FILTER (WHERE e.recaudo_id IS NOT NULL AND i.estado='activa' AND pa.id IS NULL)
      AS activos_sin_participante_financiero
  FROM iglesia.evento e
  LEFT JOIN iglesia.inscripcion i ON i.evento_id=e.id
  LEFT JOIN iglesia.participante pa ON pa.inscripcion_id=i.id
  GROUP BY e.id, e.recaudo_id, e.capacidad
)
SELECT evento_id, recaudo_id, capacidad, inscritos_activos, asegurados, temporales_vigentes,
       asegurados + temporales_vigentes AS cupos_ocupados,
       CASE WHEN capacidad IS NULL THEN NULL
            ELSE greatest(0,capacidad-asegurados-temporales_vigentes) END AS disponibles,
       activos_sin_cupo_ocupado, inscripciones_historicas, participantes_activos_vinculados,
       activos_sin_participante_financiero,
       CASE WHEN capacidad IS NOT NULL AND asegurados + temporales_vigentes > capacidad
            THEN 'REVISAR: ocupación sobre capacidad'
            WHEN activos_sin_participante_financiero > 0
            THEN 'REVISAR: inscripción sin participante financiero'
            WHEN inscritos_activos <> asegurados + temporales_vigentes
            THEN 'DIFERENCIA LEGÍTIMA POSIBLE: inscripciones sin cupo asegurado'
            ELSE 'Consistente' END AS diagnostico
FROM conteo ORDER BY evento_id;

-- Valores no asignados por modalidad; no usar abonos como sustituto de compromisos.
SELECT e.id AS evento_id, r.id AS recaudo_id, r.modalidad,
       count(pa.id) FILTER (WHERE pa.estado='activo') AS participantes_activos,
       count(pa.id) FILTER (WHERE pa.estado='activo' AND pa.compromiso IS NULL)
         AS compromisos_sin_valor,
       count(pa.id) FILTER (WHERE pa.estado='activo' AND pa.precio_adquirido IS NOT NULL)
         AS precios_adquiridos
FROM iglesia.evento e JOIN iglesia.recaudo r ON r.id=e.recaudo_id
LEFT JOIN iglesia.participante pa ON pa.recaudo_id=r.id
GROUP BY e.id,r.id,r.modalidad ORDER BY e.id;

ROLLBACK;
