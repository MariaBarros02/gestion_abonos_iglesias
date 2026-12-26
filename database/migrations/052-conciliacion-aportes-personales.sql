BEGIN;
SELECT pg_advisory_xact_lock(87102);
-- Categorías y total entregado aplican el mismo signo de anulación/devolución.
-- No se crea deuda para donaciones ni se atribuye un compromiso inexistente.
CREATE OR REPLACE FUNCTION acceso.resumen_consulta_integrante(p_hash text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE member_id bigint; result jsonb;
BEGIN
 member_id:=acceso.integrante_de_consulta(p_hash,true);
 SELECT jsonb_build_object(
   'nombre',concat_ws(' ',per.nombres,per.apellidos),
   'moneda',inst.moneda,'zona',inst.zona_horaria,
   'compromisos',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.nombre,x.participante_id)
     FROM (SELECT sp.id AS participante_id,r.id AS recaudo_id,
       coalesce(e.nombre,r.nombre) AS nombre,r.nombre AS recaudo,
       CASE WHEN r.publico AND r.publicado THEN r.descripcion
         ELSE NULL END AS descripcion,c.nombre AS categoria,r.estado,r.modalidad,
       sp.estado AS estado_participacion,sp.compromiso,sp.precio_adquirido,
       sp.abonado,sp.pendiente,sp.excedente,sp.importe_por_conciliar,
       r.fin, e.inicio AS evento_inicio,i.estado AS inscripcion_estado,
       i.cupo,i.vence AS reserva_vence,
       etapa.nombre AS etapa,etapa.fin AS etapa_fin
     FROM iglesia.saldo_participante sp
     JOIN iglesia.recaudo r ON r.id=sp.recaudo_id
     JOIN iglesia.categoria c ON c.id=r.categoria_id
     LEFT JOIN iglesia.evento e ON e.recaudo_id=r.id
     LEFT JOIN iglesia.inscripcion i ON i.id=(
       SELECT ix.id FROM iglesia.inscripcion ix
       WHERE ix.id=(SELECT pi.inscripcion_id FROM iglesia.participante pi WHERE pi.id=sp.id)
       ORDER BY ix.id DESC LIMIT 1)
     LEFT JOIN LATERAL (
       SELECT et.nombre,upper(v.periodo) AS fin
       FROM iglesia.etapa_version v
       JOIN iglesia.etapa et ON et.id=v.etapa_id
       WHERE v.recaudo_id=r.id AND v.periodo @> statement_timestamp()
         AND v.version_vigencia @> statement_timestamp()
       ORDER BY v.id DESC LIMIT 1) etapa ON r.modalidad='escalonado'
     WHERE sp.integrante_id=member_id) x),'[]'::jsonb),
   'indicadores',(SELECT jsonb_build_object(
      'abonado',coalesce(sum(s.abonado),0),
      'pendiente',coalesce(sum(s.pendiente) FILTER(WHERE s.estado='activo'),0),
      'excedente',coalesce(sum(s.excedente) FILTER(WHERE s.estado='activo'),0),
      'comprometido',coalesce(sum(s.compromiso) FILTER(WHERE s.estado='activo'),0))
     FROM iglesia.saldo_participante s WHERE s.integrante_id=member_id),
   'entregado',(SELECT coalesce(sum(CASE WHEN m.tipo='abono' THEN m.monto
       WHEN m.tipo IN ('anulacion','devolucion') THEN -m.monto ELSE 0 END),0)
     FROM iglesia.movimiento m
     WHERE m.pagador_id=member_id AND m.precision_recepcion='EXACT'),
   'desglose_aportes',(SELECT jsonb_build_object(
     'propios',coalesce(sum(CASE WHEN m.tipo='abono' THEN m.monto
         WHEN m.tipo IN ('anulacion','devolucion') THEN -m.monto ELSE 0 END)
       FILTER (WHERE m.beneficiario_id=member_id),0),
     'terceros',coalesce(sum(CASE WHEN m.tipo='abono' THEN m.monto
         WHEN m.tipo IN ('anulacion','devolucion') THEN -m.monto ELSE 0 END)
       FILTER (WHERE m.beneficiario_id IS NOT NULL
         AND m.beneficiario_id<>member_id),0),
     'voluntarios',coalesce(sum(CASE WHEN m.tipo='abono' THEN m.monto
         WHEN m.tipo IN ('anulacion','devolucion') THEN -m.monto ELSE 0 END)
       FILTER (WHERE m.beneficiario_id IS NULL),0))
     FROM iglesia.movimiento m
     WHERE m.pagador_id=member_id AND m.precision_recepcion='EXACT'),
   'evolucion_aportes',coalesce((
     SELECT jsonb_agg(jsonb_build_object('mes',x.mes,'entregado',x.entregado)
       ORDER BY x.mes)
     FROM (SELECT to_char(coalesce(m.fecha_recepcion,
           (m.recepcion_original AT TIME ZONE inst.zona_horaria)::date),
           'YYYY-MM') AS mes,
       sum(CASE WHEN m.tipo='abono' THEN m.monto
            WHEN m.tipo IN ('anulacion','devolucion') THEN -m.monto
            ELSE 0 END) AS entregado
       FROM iglesia.movimiento m
       WHERE m.pagador_id=member_id AND m.precision_recepcion='EXACT'
         AND m.tipo IN ('abono','anulacion','devolucion')
       GROUP BY 1 ORDER BY 1 DESC LIMIT 12) x),'[]'::jsonb),
   'recaudos_relacionados',coalesce((
     SELECT jsonb_agg(to_jsonb(x) ORDER BY x.nombre)
     FROM (SELECT r.id,r.nombre,r.estado,
       EXISTS(SELECT 1 FROM iglesia.destinatario d
              WHERE d.recaudo_id=r.id AND d.integrante_id=member_id) AS dirigido,
       EXISTS(SELECT 1 FROM iglesia.participante p
              WHERE p.recaudo_id=r.id AND p.integrante_id=member_id) AS compromiso,
       EXISTS(SELECT 1 FROM iglesia.movimiento m
              WHERE m.recaudo_id=r.id AND (m.pagador_id=member_id
                OR m.beneficiario_id=member_id)) AS historial
       FROM iglesia.recaudo r WHERE
         EXISTS(SELECT 1 FROM iglesia.destinatario d
                WHERE d.recaudo_id=r.id AND d.integrante_id=member_id)
         OR EXISTS(SELECT 1 FROM iglesia.participante p
                   WHERE p.recaudo_id=r.id AND p.integrante_id=member_id)
         OR EXISTS(SELECT 1 FROM iglesia.movimiento m
                   WHERE m.recaudo_id=r.id AND (m.pagador_id=member_id
                     OR m.beneficiario_id=member_id))) x),'[]'::jsonb)
 ) INTO result FROM iglesia.persona per CROSS JOIN iglesia.instancia inst
 WHERE per.id=member_id AND inst.id=1;
 RETURN result;
END $$;
CREATE OR REPLACE FUNCTION acceso.movimientos_consulta_integrante(
 p_hash text,p_seccion text,p_desde date,p_hasta date,p_busqueda text,
 p_tipo text,p_recaudo bigint,p_limite integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE member_id bigint; result jsonb; zona text;
BEGIN
 member_id:=acceso.integrante_de_consulta(p_hash,true);
 IF p_seccion NOT IN ('abonos','entregados','recibidos')
 OR p_limite NOT BETWEEN 1 AND 10 OR p_offset NOT BETWEEN 0 AND 1000000
 OR length(coalesce(p_busqueda,''))>120 OR p_tipo IS NULL
 OR p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta
 THEN RAISE EXCEPTION 'parametros_invalidos' USING ERRCODE='22023'; END IF;
 SELECT zona_horaria INTO zona FROM iglesia.instancia WHERE id=1;
 WITH datos AS (
   SELECT m.id,r.nombre AS recaudo,coalesce(e.nombre,r.nombre) AS nombre,
     m.tipo,m.monto,m.moneda,mp.nombre AS metodo,
     coalesce(CASE WHEN m.tipo='abono' THEN m.fecha_recepcion
       ELSE (m.efectivo AT TIME ZONE zona)::date END,
       m.fecha_recepcion) AS fecha,
     CASE WHEN m.tipo='abono' THEN 'Aplicado'
       WHEN m.tipo='anulacion' THEN 'Anulado'
       WHEN m.tipo='devolucion' THEN 'Devuelto'
       ELSE 'Trasladado' END AS estado,
     CASE WHEN m.participante_id IS NULL AND m.beneficiario_id IS NULL THEN 'Donación general'
       WHEN m.participante_id IS NOT NULL AND m.beneficiario_id=member_id THEN 'Mi compromiso'
       ELSE 'Aporte para otra persona' END AS destino,
     CASE WHEN m.pagador_id=member_id THEN 'Propio'
       WHEN m.pagador_id IS NULL THEN 'Pagador no identificado'
       ELSE 'Aporte recibido de un tercero' END AS origen
   FROM iglesia.movimiento m
   JOIN iglesia.recaudo r ON r.id=m.recaudo_id
   LEFT JOIN iglesia.evento e ON e.recaudo_id=r.id
   LEFT JOIN iglesia.medio_pago mp ON mp.id=m.medio_id
   WHERE
     ((p_seccion='abonos' AND EXISTS(
       SELECT 1 FROM iglesia.participante p
       WHERE p.id=m.participante_id AND p.integrante_id=member_id))
       OR (p_seccion='entregados' AND m.pagador_id=member_id)
       OR (p_seccion='recibidos' AND m.beneficiario_id=member_id
         AND m.pagador_id IS DISTINCT FROM member_id))
     AND (p_recaudo IS NULL OR m.recaudo_id=p_recaudo)
     AND (p_tipo='' OR m.tipo=p_tipo)
     AND (p_desde IS NULL OR coalesce(CASE WHEN m.tipo='abono' THEN m.fecha_recepcion
       ELSE (m.efectivo AT TIME ZONE zona)::date END,m.fecha_recepcion)>=p_desde)
     AND (p_hasta IS NULL OR coalesce(CASE WHEN m.tipo='abono' THEN m.fecha_recepcion
       ELSE (m.efectivo AT TIME ZONE zona)::date END,m.fecha_recepcion)<=p_hasta)
     AND (p_busqueda='' OR translate(lower(coalesce(e.nombre,r.nombre)),
       'áéíóúüñ','aeiouun') LIKE '%' ||
       translate(lower(p_busqueda),'áéíóúüñ','aeiouun') || '%')
 ), pagina AS (
   SELECT * FROM datos ORDER BY fecha DESC NULLS LAST,id DESC
   LIMIT p_limite OFFSET p_offset
 )
 SELECT jsonb_build_object('total',(SELECT count(*) FROM datos),
   'items',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.fecha DESC NULLS LAST,p.id DESC)
      FROM pagina p),'[]'::jsonb))
 INTO result;
 RETURN result;
END $$;
COMMIT;
