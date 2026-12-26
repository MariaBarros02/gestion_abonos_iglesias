BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- El mismo cálculo admite una fecha explícita para regresiones deterministas.
CREATE OR REPLACE FUNCTION iglesia.precio_escalonado_en(p_recaudo bigint,p_instante timestamptz)
RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT v.precio FROM iglesia.etapa_version v
 WHERE v.recaudo_id=p_recaudo
   AND v.version_vigencia @> statement_timestamp()
   AND lower(v.periodo)<=p_instante
 ORDER BY (v.periodo @> p_instante) DESC,lower(v.periodo) DESC,v.id DESC LIMIT 1
$$;
REVOKE ALL ON FUNCTION iglesia.precio_escalonado_en(bigint,timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iglesia.precio_escalonado_en(bigint,timestamptz) TO abonos_app;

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
      FILTER (WHERE m.precision_recepcion='EXACT'),0) AS abonado,
    coalesce(sum(CASE WHEN m.tipo IN ('abono','traslado_entrada') THEN m.monto ELSE -m.monto END)
      FILTER (WHERE m.precision_recepcion='DATE_ONLY'),0) AS importe_por_conciliar
  FROM iglesia.participante p
  LEFT JOIN iglesia.movimiento m ON m.participante_id=p.id
  GROUP BY p.id
), compromiso_actual AS (
  SELECT t.*,r.modalidad,
    CASE WHEN t.precio_adquirido IS NOT NULL THEN t.precio_adquirido
      WHEN r.modalidad='escalonado' THEN coalesce(iglesia.precio_escalonado_en(t.recaudo_id,statement_timestamp()),t.compromiso_registrado)
      ELSE t.compromiso_registrado END AS valor_actual
  FROM totales t
  JOIN iglesia.recaudo r ON r.id=t.recaudo_id

)
SELECT id,recaudo_id,integrante_id,estado,
  valor_actual::numeric(18,2) AS compromiso,precio_adquirido,abonado,
  CASE WHEN valor_actual IS NULL OR estado='cancelado' THEN 0
    ELSE greatest(0,valor_actual-abonado) END AS pendiente,
  CASE WHEN valor_actual IS NULL OR estado='cancelado' THEN 0
    ELSE greatest(0,abonado-valor_actual) END AS excedente,
  importe_por_conciliar
FROM compromiso_actual;

-- No se reescriben precios históricos ni movimientos financieros.
COMMIT;
