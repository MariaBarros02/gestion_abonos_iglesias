BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Compromiso escalonado consultado en tiempo real: evita que un cambio de
-- etapa deje importes persistidos desactualizados hasta el próximo abono.
-- El precio adquirido (registrado por los disparadores de movimientos)
-- prevalece siempre. En ausencia de etapa vigente se mantiene la última
-- etapa aplicable a la fecha de consulta, sin inventar precio cero.
-- Conserva EXACT y DATE_ONLY separados conforme a la migración 030.
CREATE OR REPLACE VIEW iglesia.saldo_participante AS
WITH totales AS (
  SELECT p.id,p.recaudo_id,p.integrante_id,p.estado,p.compromiso AS compromiso_registrado,
    p.precio_adquirido,
    coalesce(sum(CASE WHEN m.tipo IN ('abono','traslado_entrada') THEN m.monto ELSE -m.monto END)
      FILTER (WHERE m.precision_recepcion='EXACT'),0)::numeric(18,2) AS abonado,
    coalesce(sum(CASE WHEN m.tipo IN ('abono','traslado_entrada') THEN m.monto ELSE -m.monto END)
      FILTER (WHERE m.precision_recepcion='DATE_ONLY'),0)::numeric(18,2) AS importe_por_conciliar
  FROM iglesia.participante p
  LEFT JOIN iglesia.movimiento m ON m.participante_id=p.id
  GROUP BY p.id
), compromiso_actual AS (
  SELECT t.*,r.modalidad,
    CASE WHEN t.precio_adquirido IS NOT NULL THEN t.precio_adquirido
      WHEN r.modalidad='escalonado' THEN coalesce(v.precio,t.compromiso_registrado)
      ELSE t.compromiso_registrado END::numeric(18,2) AS valor_actual
  FROM totales t
  JOIN iglesia.recaudo r ON r.id=t.recaudo_id
  LEFT JOIN LATERAL (
    SELECT version.precio
    FROM iglesia.etapa_version version
    WHERE version.recaudo_id=t.recaudo_id
      AND version.version_vigencia @> statement_timestamp()
      AND lower(version.periodo)<=statement_timestamp()
    ORDER BY (version.periodo @> statement_timestamp()) DESC,
      lower(version.periodo) DESC,version.id DESC
    LIMIT 1
  ) v ON r.modalidad='escalonado'
)
SELECT id,recaudo_id,integrante_id,estado,
  valor_actual AS compromiso,precio_adquirido,abonado,
  CASE WHEN valor_actual IS NULL OR estado='cancelado' THEN 0::numeric(18,2)
    ELSE greatest(0,valor_actual-abonado) END::numeric(18,2) AS pendiente,
  CASE WHEN valor_actual IS NULL OR estado='cancelado' THEN 0::numeric(18,2)
    ELSE greatest(0,abonado-valor_actual) END::numeric(18,2) AS excedente,
  importe_por_conciliar
FROM compromiso_actual;

-- No se reescriben precios históricos ni movimientos financieros.
COMMIT;
