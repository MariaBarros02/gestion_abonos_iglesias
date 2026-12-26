BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Historial del compromiso: identidad resuelta por sesión, verificación de
-- pertenencia en BD antes de consultar el movimiento solicitado.
CREATE OR REPLACE FUNCTION acceso.detalle_movimientos_compromiso(
 p_hash text,p_participante bigint,p_limite integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE member_id bigint; payload jsonb; zona text;
BEGIN
 member_id:=acceso.integrante_de_consulta(p_hash,true);
 IF p_limite NOT BETWEEN 1 AND 10 OR p_offset NOT BETWEEN 0 AND 1000000
   OR p_participante IS NULL OR NOT EXISTS (
     SELECT 1 FROM iglesia.participante p
     WHERE p.id=p_participante AND p.integrante_id=member_id)
 THEN RAISE EXCEPTION 'acceso_denegado' USING ERRCODE='42501'; END IF;
 SELECT zona_horaria INTO zona FROM iglesia.instancia WHERE id=1;
 WITH historial AS (
  SELECT m.id,m.tipo,m.monto,m.moneda,mp.nombre AS metodo,
    coalesce(CASE WHEN m.tipo='abono' THEN m.fecha_recepcion
      ELSE (m.efectivo AT TIME ZONE zona)::date END,m.fecha_recepcion) AS fecha,
    CASE WHEN m.tipo='abono' THEN 'Aplicado'
      WHEN m.tipo='anulacion' THEN 'Anulado'
      WHEN m.tipo='devolucion' THEN 'Devuelto'
      ELSE 'Trasladado' END AS estado
  FROM iglesia.movimiento m
  LEFT JOIN iglesia.medio_pago mp ON mp.id=m.medio_id
  WHERE m.participante_id=p_participante
 ), pagina AS (
  SELECT * FROM historial ORDER BY fecha DESC NULLS LAST,id DESC
  LIMIT p_limite OFFSET p_offset
 )
 SELECT jsonb_build_object('total',(SELECT count(*) FROM historial),
    'items',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.fecha DESC NULLS LAST,p.id DESC)
       FROM pagina p),'[]'::jsonb)) INTO payload;
 RETURN payload;
END $$;
REVOKE ALL ON FUNCTION acceso.detalle_movimientos_compromiso(text,bigint,integer,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.detalle_movimientos_compromiso(text,bigint,integer,integer) TO abonos_app;
COMMIT;
