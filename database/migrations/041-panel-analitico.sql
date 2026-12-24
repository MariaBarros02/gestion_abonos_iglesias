BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Lecturas analíticas únicamente para personal autorizado; sin SELECT directo al cliente.
-- monto_caja evita duplicar traslados y aplica anulaciones/reembolsos a la caja neta.
-- fecha_recepcion es la fecha de negocio conservada; no se inventan horas históricas.
CREATE OR REPLACE FUNCTION acceso.panel_analitico(p_huella text, p_desde date, p_hasta date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE resultado jsonb; zona text;
BEGIN
 IF NOT EXISTS (SELECT 1 FROM acceso.sesion_activa(p_huella) s WHERE s.rol IN ('pastoral','operador'))
 THEN RAISE EXCEPTION 'acceso_denegado' USING ERRCODE='42501'; END IF;
 IF p_desde IS NULL OR p_hasta IS NULL OR p_desde>p_hasta OR p_hasta-p_desde>36525
 THEN RAISE EXCEPTION 'periodo_invalido' USING ERRCODE='22023'; END IF;
 SELECT coalesce(i.zona_horaria,'America/Bogota') INTO zona FROM iglesia.instancia i WHERE i.id=1;
 WITH movimientos AS (
   SELECT m.id, m.recaudo_id, r.nombre AS recaudo, r.categoria_id, c.nombre AS categoria,
     m.tipo, m.monto, caja.monto_caja, m.moneda, m.medio_id, mp.nombre AS medio,
     CASE WHEN m.tipo='abono' THEN
       coalesce(m.fecha_recepcion,(m.recepcion_original AT TIME ZONE zona)::date)
     ELSE (m.efectivo AT TIME ZONE zona)::date END AS fecha
   FROM iglesia.movimiento_firmado caja
   JOIN iglesia.movimiento m ON m.id=caja.id
   JOIN iglesia.recaudo r ON r.id=m.recaudo_id
   JOIN iglesia.categoria c ON c.id=r.categoria_id
   LEFT JOIN iglesia.medio_pago mp ON mp.id=m.medio_id
 ), periodo AS (
   SELECT * FROM movimientos WHERE fecha BETWEEN p_desde AND p_hasta
 ), saldos AS (
   SELECT s.recaudo_id,
     sum(s.pendiente) FILTER (WHERE s.estado='activo') AS pendiente,
     sum(s.compromiso) FILTER (WHERE s.estado='activo') AS compromiso,
     sum(s.excedente) FILTER (WHERE s.estado='activo') AS excedente
   FROM iglesia.saldo_participante s GROUP BY s.recaudo_id
 ), recaudado_total AS (
   SELECT recaudo_id,sum(monto_caja) AS neto FROM movimientos GROUP BY recaudo_id
 ), recaudado_periodo AS (
   SELECT recaudo_id,sum(monto_caja) AS neto FROM periodo GROUP BY recaudo_id
 ), cupos AS (
   SELECT i.evento_id,
     count(*) FILTER (WHERE i.estado='activa') AS inscritos,
     count(*) FILTER (WHERE i.estado='activa' AND i.cupo='asegurado') AS asegurados,
     count(*) FILTER (WHERE i.estado='activa' AND i.cupo='temporal'
       AND i.vence>statement_timestamp()) AS temporales
   FROM iglesia.inscripcion i GROUP BY i.evento_id
 )
 SELECT jsonb_build_object(
   'moneda',coalesce((SELECT moneda FROM iglesia.instancia WHERE id=1),'COP'),
   'zona',zona, 'desde',p_desde,'hasta',p_hasta,
   'kpis',jsonb_build_object(
     'recaudado_neto',coalesce((SELECT sum(monto_caja) FROM periodo),0),
     'recibido',coalesce((SELECT sum(monto) FROM periodo WHERE tipo='abono'),0),
     'devuelto',coalesce((SELECT sum(monto) FROM periodo WHERE tipo='devolucion'),0),
     'pendiente_actual',coalesce((SELECT sum(pendiente) FROM saldos),0),
     'excedente_actual',coalesce((SELECT sum(excedente) FROM saldos),0),
     'recaudos_activos',(SELECT count(*) FROM iglesia.recaudo WHERE estado='activo'),
     'eventos_activos',(SELECT count(*) FROM iglesia.evento WHERE estado='activo'),
     'abonos',(SELECT count(*) FROM periodo WHERE tipo='abono'),
     'anulaciones',(SELECT count(*) FROM periodo WHERE tipo='anulacion'),
     'traslados',(SELECT count(*) FROM periodo WHERE tipo='traslado_salida')
   ),
   'evolucion',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY dia) FROM
     (SELECT fecha AS dia,
       sum(monto) FILTER (WHERE tipo='abono') AS recibido,
       sum(monto) FILTER (WHERE tipo='devolucion') AS devuelto,
       sum(monto_caja) AS neto
      FROM periodo GROUP BY fecha ORDER BY fecha) t),'[]'::jsonb),
   'categorias',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY neto DESC) FROM
     (SELECT categoria_id,categoria,sum(monto_caja) AS neto
      FROM periodo GROUP BY categoria_id,categoria) t),'[]'::jsonb),
   'medios',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY neto DESC) FROM
     (SELECT medio, count(*) AS operaciones,sum(monto_caja) AS neto
      FROM periodo GROUP BY medio) t),'[]'::jsonb),
   'tipos',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY operaciones DESC) FROM
     (SELECT tipo,count(*) AS operaciones,sum(monto) AS importe FROM periodo GROUP BY tipo) t),'[]'::jsonb),
   'recaudos',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY pendiente DESC,id DESC) FROM
     (SELECT r.id,r.nombre,r.estado,r.modalidad,r.meta,r.fin,c.nombre AS categoria,
       coalesce(p.neto,0) AS periodo_neto,
       coalesce(rt.neto,0) AS acumulado_neto,
       coalesce(s.pendiente,0) AS pendiente,
       coalesce(s.compromiso,0) AS compromiso,
       coalesce(s.excedente,0) AS excedente,
       (SELECT count(*) FROM iglesia.participante pp WHERE pp.recaudo_id=r.id AND pp.estado='activo') AS participantes
      FROM iglesia.recaudo r
      JOIN iglesia.categoria c ON c.id=r.categoria_id
      LEFT JOIN saldos s ON s.recaudo_id=r.id
      LEFT JOIN recaudado_periodo p ON p.recaudo_id=r.id
      LEFT JOIN recaudado_total rt ON rt.recaudo_id=r.id) t),'[]'::jsonb),
   'eventos',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY inicio DESC,id DESC) FROM
     (SELECT e.id,e.nombre,e.estado,e.inicio,e.inscripcion_fin,e.capacidad,e.recaudo_id,
       coalesce(c.inscritos,0) AS inscritos,
       coalesce(c.asegurados,0) AS asegurados,
       coalesce(c.temporales,0) AS temporales,
       coalesce(c.asegurados,0)+coalesce(c.temporales,0) AS ocupados,
       CASE WHEN e.capacidad IS NULL THEN NULL
         ELSE greatest(0,e.capacidad-coalesce(c.asegurados,0)-coalesce(c.temporales,0)) END AS disponibles,
       greatest(0,coalesce(c.inscritos,0)-coalesce(c.asegurados,0)-coalesce(c.temporales,0)) AS sin_cupo,
       coalesce(p.neto,0) AS periodo_neto,
       coalesce(s.pendiente,0) AS pendiente
      FROM iglesia.evento e
      LEFT JOIN cupos c ON c.evento_id=e.id
      LEFT JOIN recaudado_periodo p ON p.recaudo_id=e.recaudo_id
      LEFT JOIN saldos s ON s.recaudo_id=e.recaudo_id) t),'[]'::jsonb),
   'recientes',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY fecha DESC,id DESC) FROM
     (SELECT id,fecha,recaudo,tipo,monto,moneda,medio
      FROM periodo ORDER BY fecha DESC,id DESC LIMIT 12) t),'[]'::jsonb)
 ) INTO resultado;
 RETURN resultado;
END $$;

REVOKE ALL ON FUNCTION acceso.panel_analitico(text,date,date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.panel_analitico(text,date,date) TO abonos_app;
COMMIT;
