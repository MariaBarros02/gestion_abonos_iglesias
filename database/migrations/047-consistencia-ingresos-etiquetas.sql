BEGIN;
SELECT pg_advisory_xact_lock(87102);
-- La cifra recibida excluye anulaciones, pero no descuenta devoluciones;
-- neto incorpora anulaciones y devoluciones, sin duplicar traslados.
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
     'recibido',coalesce((SELECT sum(monto) FROM periodo WHERE tipo='abono'),0)
       -coalesce((SELECT sum(monto) FROM periodo WHERE tipo='anulacion'),0),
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
       (coalesce(sum(monto) FILTER (WHERE tipo='abono'),0)
         -coalesce(sum(monto) FILTER (WHERE tipo='anulacion'),0)) AS recibido,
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
CREATE OR REPLACE FUNCTION acceso.consultar_reporte_analitico(
 p_huella text, p_tipo text, p_desde date, p_hasta date,
 p_limite integer, p_offset integer, p_busqueda text DEFAULT '',
 p_categoria bigint DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE consulta text; resultado jsonb; zona text;
BEGIN
 IF NOT EXISTS (SELECT 1 FROM acceso.sesion_activa(p_huella) s WHERE s.rol IN ('pastoral','operador'))
 THEN RAISE EXCEPTION 'acceso_denegado' USING ERRCODE='42501'; END IF;
 IF p_desde IS NULL OR p_hasta IS NULL OR p_desde>p_hasta OR p_hasta-p_desde>36525
 OR p_limite NOT BETWEEN 1 AND 500 OR p_offset NOT BETWEEN 0 AND 1000000
 OR length(coalesce(p_busqueda,''))>200
 THEN RAISE EXCEPTION 'parametros_invalidos' USING ERRCODE='22023'; END IF;
 SELECT coalesce(zona_horaria,'America/Bogota') INTO zona FROM iglesia.instancia WHERE id=1;
 IF p_tipo='recaudacion_periodo' THEN
  consulta := $q$SELECT row_number() over (ORDER BY fecha DESC) AS orden,
   fecha, sum(monto_caja) AS neto,
   (coalesce(sum(monto) FILTER (WHERE tipo='abono'),0)
        -coalesce(sum(monto) FILTER (WHERE tipo='anulacion'),0)) AS recibido,
   coalesce(sum(monto) FILTER (WHERE tipo='devolucion'),0) AS devuelto
   FROM (SELECT m.*,caja.monto_caja,CASE WHEN m.tipo='abono' THEN
    coalesce(m.fecha_recepcion,(m.recepcion_original AT TIME ZONE 'America/Bogota')::date)
    ELSE (m.efectivo AT TIME ZONE 'America/Bogota')::date END fecha
    FROM iglesia.movimiento m JOIN iglesia.movimiento_firmado caja ON caja.id=m.id) x
   WHERE fecha BETWEEN $1 AND $2 GROUP BY fecha$q$;
 ELSIF p_tipo='recaudacion_concepto' THEN
  consulta := $q$SELECT row_number() over (ORDER BY sum(caja.monto_caja) DESC,r.id) orden,
   r.nombre AS recaudo,c.nombre AS categoria,
   sum(caja.monto_caja) AS neto
   FROM iglesia.movimiento_firmado caja JOIN iglesia.movimiento m ON m.id=caja.id
   JOIN iglesia.recaudo r ON r.id=m.recaudo_id
   JOIN iglesia.categoria c ON c.id=r.categoria_id
   WHERE CASE WHEN m.tipo='abono' THEN
    coalesce(m.fecha_recepcion,(m.recepcion_original AT TIME ZONE 'America/Bogota')::date)
    ELSE (m.efectivo AT TIME ZONE 'America/Bogota')::date END BETWEEN $1 AND $2
   GROUP BY r.id,r.nombre,c.nombre$q$;
 ELSIF p_tipo='metodos' THEN
  consulta := $q$SELECT row_number() over (ORDER BY sum(caja.monto_caja) DESC) orden,
   mp.nombre AS metodo,count(*) AS operaciones,sum(caja.monto_caja) AS neto
   FROM iglesia.movimiento_firmado caja JOIN iglesia.movimiento m ON m.id=caja.id
   JOIN iglesia.medio_pago mp ON mp.id=m.medio_id
   WHERE CASE WHEN m.tipo='abono' THEN
    coalesce(m.fecha_recepcion,(m.recepcion_original AT TIME ZONE 'America/Bogota')::date)
    ELSE (m.efectivo AT TIME ZONE 'America/Bogota')::date END BETWEEN $1 AND $2
   GROUP BY mp.nombre$q$;
 ELSIF p_tipo IN ('anulaciones','devoluciones','traslados') THEN
  consulta := $q$SELECT row_number() over (ORDER BY m.registrado DESC,m.id DESC) orden,
   m.id, m.tipo, r.nombre AS recaudo,m.monto,m.moneda,
   CASE WHEN m.tipo='abono' THEN
    coalesce(m.fecha_recepcion,(m.recepcion_original AT TIME ZONE 'America/Bogota')::date)
    ELSE (m.efectivo AT TIME ZONE 'America/Bogota')::date END AS fecha,
   m.motivo,
   (WITH RECURSIVE origen AS (
       SELECT original.id,original.tipo,original.origen_id,ARRAY[original.id] AS visitados
       FROM iglesia.movimiento original WHERE original.id=m.origen_id
       UNION ALL
       SELECT siguiente.id,siguiente.tipo,siguiente.origen_id,
         origen.visitados || siguiente.id
       FROM origen JOIN iglesia.movimiento siguiente ON siguiente.id=origen.origen_id
       WHERE NOT (siguiente.id=ANY(origen.visitados))
     )
     SELECT id FROM origen WHERE tipo='abono'
     ORDER BY array_length(visitados,1) DESC LIMIT 1) AS id_abono_original
   FROM iglesia.movimiento m JOIN iglesia.recaudo r ON r.id=m.recaudo_id
   WHERE CASE WHEN m.tipo='abono' THEN
    coalesce(m.fecha_recepcion,(m.recepcion_original AT TIME ZONE 'America/Bogota')::date)
    ELSE (m.efectivo AT TIME ZONE 'America/Bogota')::date END BETWEEN $1 AND $2$q$;
  IF p_tipo='anulaciones' THEN consulta:=consulta||' AND m.tipo=''anulacion''';
  ELSIF p_tipo='devoluciones' THEN consulta:=consulta||' AND m.tipo=''devolucion''';
  ELSE consulta:=consulta||' AND m.tipo IN (''traslado_salida'',''traslado_entrada'')'; END IF;
 ELSIF p_tipo='operadores' THEN
  consulta := $q$SELECT row_number() over (ORDER BY count(*) DESC) orden,
   concat_ws(' ',p.nombres,p.apellidos) AS operador,count(*) AS operaciones,
   sum(m.monto) FILTER (WHERE m.tipo='abono') AS importes_registrados
   FROM iglesia.movimiento m JOIN iglesia.usuario u ON u.id=m.registrador_id
   JOIN iglesia.persona p ON p.id=u.persona_id
   WHERE (m.registrado AT TIME ZONE 'America/Bogota')::date BETWEEN $1 AND $2
   GROUP BY u.id,p.nombres,p.apellidos$q$;
 ELSIF p_tipo='diezmos' THEN
  IF p_categoria IS NULL OR NOT EXISTS (SELECT 1 FROM iglesia.categoria WHERE id=p_categoria)
  THEN RAISE EXCEPTION 'categoria_requerida' USING ERRCODE='22023'; END IF;
  -- Identificación explícita por categoría configurada, no por textos en nombres.
  -- RN-040: diezmos modelados como recaudos permanentes y fecha de recepción.
  consulta := $q$SELECT row_number() over (ORDER BY mes DESC) orden,
    mes, count(*) FILTER (WHERE m.tipo='abono') AS abonos,
    sum(caja.monto_caja) AS neto,
    (coalesce(sum(m.monto) FILTER (WHERE m.tipo='abono'),0)
       -coalesce(sum(m.monto) FILTER (WHERE m.tipo='anulacion'),0)) AS recibido
   FROM (SELECT m.*,
     to_char(coalesce(m.fecha_recepcion,
       (m.recepcion_original AT TIME ZONE 'America/Bogota')::date),'YYYY-MM') mes
     FROM iglesia.movimiento m) m
   JOIN iglesia.movimiento_firmado caja ON caja.id=m.id
   JOIN iglesia.recaudo r ON r.id=m.recaudo_id
   WHERE r.categoria_id=$6 AND r.permanente
     AND coalesce(m.fecha_recepcion,(m.recepcion_original AT TIME ZONE 'America/Bogota')::date)
       BETWEEN $1 AND $2
   GROUP BY mes$q$;
 ELSIF p_tipo='participantes' THEN
  consulta := $q$SELECT row_number() over (ORDER BY i.creada DESC,i.id DESC) orden,
   i.id AS inscripcion_id,e.nombre AS evento,i.integrante_id,
   i.estado,i.cupo,coalesce(s.abonado,0) AS abonado,
   coalesce(s.compromiso,CASE WHEN r.modalidad='fijo' THEN r.precio END) AS compromiso,
   CASE WHEN s.id IS NOT NULL AND s.compromiso IS NULL AND r.modalidad='fijo'
     AND p.estado='activo'
     THEN greatest(0,r.precio-coalesce(s.abonado,0))
     ELSE s.pendiente END AS pendiente
   FROM iglesia.inscripcion i
   JOIN iglesia.evento e ON e.id=i.evento_id
   LEFT JOIN iglesia.recaudo r ON r.id=e.recaudo_id
   LEFT JOIN iglesia.participante p ON p.inscripcion_id=i.id
   LEFT JOIN iglesia.saldo_participante s ON s.id=p.id
   WHERE (i.creada AT TIME ZONE 'America/Bogota')::date BETWEEN $1 AND $2$q$;
 ELSIF p_tipo='finanzas_eventos' THEN
  consulta := $q$SELECT row_number() over (ORDER BY coalesce(x.neto,0) DESC,e.id) orden,
   e.id AS evento_id,e.nombre AS evento,r.nombre AS recaudo,r.modalidad,
   coalesce(x.neto,0) AS neto_periodo,
   coalesce(s.compromiso,0) AS compromiso_actual,
   coalesce(s.pendiente,0) AS pendiente_actual,
   coalesce(s.excedente,0) AS excedente_actual
   FROM iglesia.evento e JOIN iglesia.recaudo r ON r.id=e.recaudo_id
   LEFT JOIN (SELECT m.recaudo_id,sum(caja.monto_caja) AS neto
      FROM iglesia.movimiento m JOIN iglesia.movimiento_firmado caja ON caja.id=m.id
      WHERE (CASE WHEN m.tipo='abono' THEN
        coalesce(m.fecha_recepcion,(m.recepcion_original AT TIME ZONE 'America/Bogota')::date)
        ELSE (m.efectivo AT TIME ZONE 'America/Bogota')::date END) BETWEEN $1 AND $2
      GROUP BY m.recaudo_id) x ON x.recaudo_id=r.id
   LEFT JOIN (SELECT recaudo_id,sum(compromiso) FILTER (WHERE estado='activo') AS compromiso,
      sum(pendiente) FILTER (WHERE estado='activo') AS pendiente,
      sum(excedente) FILTER (WHERE estado='activo') AS excedente
      FROM iglesia.saldo_participante GROUP BY recaudo_id) s ON s.recaudo_id=r.id$q$;
 ELSIF p_tipo='estados_integrantes' THEN
  consulta := $q$SELECT row_number() over (ORDER BY count(*) DESC) orden,
    i.estado,count(*) AS integrantes
    FROM iglesia.integrante i GROUP BY i.estado$q$;
 ELSIF p_tipo='generos' THEN
  consulta := $q$SELECT row_number() over (ORDER BY count(*) DESC) orden,
    CASE p.genero WHEN 'M' THEN 'Masculino'
      WHEN 'F' THEN 'Femenino' ELSE 'No responde' END AS genero,
      count(*) AS integrantes
    FROM iglesia.integrante i JOIN iglesia.persona p ON p.id=i.id
    WHERE i.estado='activo' AND NOT i.tratamiento_restringido
    GROUP BY p.genero$q$;
 ELSIF p_tipo='pendientes' THEN
  consulta := $q$SELECT row_number() over (ORDER BY s.pendiente DESC,s.id) orden,
   concat_ws(' ',per.nombres,per.apellidos) AS integrante,
   r.nombre AS recaudo,s.compromiso,s.abonado,s.pendiente,s.excedente
   FROM iglesia.saldo_participante s
   JOIN iglesia.recaudo r ON r.id=s.recaudo_id
   JOIN iglesia.persona per ON per.id=s.integrante_id
   WHERE s.estado='activo' AND s.pendiente>0$q$;
 ELSIF p_tipo='personas' THEN
  consulta := $q$SELECT row_number() over (ORDER BY s.pendiente DESC,s.id) orden,
   concat_ws(' ',per.nombres,per.apellidos) AS integrante,
   r.nombre AS recaudo,s.compromiso,s.abonado,s.pendiente,s.excedente
   FROM iglesia.saldo_participante s
   JOIN iglesia.recaudo r ON r.id=s.recaudo_id
   JOIN iglesia.persona per ON per.id=s.integrante_id
   WHERE s.estado='activo'$q$;
 ELSIF p_tipo IN ('eventos','cupos') THEN
  consulta := $q$SELECT row_number() over (ORDER BY e.inicio DESC,e.id DESC) orden,
   e.nombre AS evento,e.estado,e.inicio,e.capacidad,
   count(i.id) FILTER (WHERE i.estado='activa') inscritos,
   count(i.id) FILTER (WHERE i.estado='activa' AND i.cupo='asegurado') asegurados,
   count(i.id) FILTER (WHERE i.estado='activa' AND i.cupo='temporal' AND i.vence>statement_timestamp()) temporales,
   CASE WHEN e.capacidad IS NULL THEN NULL ELSE greatest(0,e.capacidad -
     count(i.id) FILTER (WHERE i.estado='activa' AND (i.cupo='asegurado'
      OR (i.cupo='temporal' AND i.vence>statement_timestamp())))) END disponibles
   FROM iglesia.evento e LEFT JOIN iglesia.inscripcion i ON i.evento_id=e.id
   GROUP BY e.id$q$;
 ELSIF p_tipo='inscripciones' THEN
  -- Una fila por inscripción + participantes de recaudo del evento añadidos
  -- manualmente, sin inventar ni duplicar inscripciones.
  consulta := $q$SELECT row_number() over (ORDER BY z.fecha DESC,z.orden_id DESC) orden,
    z.evento,z.participante,z.estado,z.cupo,z.estado_participacion,
    z.compromiso,z.abonado,z.pendiente,z.fecha
  FROM (
    SELECT e.nombre AS evento,concat_ws(' ',per.nombres,per.apellidos) AS participante,
      i.estado,i.cupo,p.estado AS estado_participacion,
      sp.compromiso,sp.abonado,sp.pendiente,i.creada AS fecha,i.id AS orden_id
    FROM iglesia.inscripcion i
    JOIN iglesia.evento e ON e.id=i.evento_id
    JOIN iglesia.persona per ON per.id=i.integrante_id
    LEFT JOIN iglesia.participante p ON p.inscripcion_id=i.id
    LEFT JOIN iglesia.saldo_participante sp ON sp.id=p.id
    WHERE (i.creada AT TIME ZONE 'America/Bogota')::date BETWEEN $1 AND $2
    UNION ALL
    SELECT e.nombre,concat_ws(' ',per.nombres,per.apellidos),'sin_inscripcion'::text,
      NULL::text,p.estado,sp.compromiso,sp.abonado,sp.pendiente,p.creado,p.id
    FROM iglesia.participante p
    JOIN iglesia.recaudo r ON r.id=p.recaudo_id
    JOIN iglesia.evento e ON e.recaudo_id=r.id
    JOIN iglesia.persona per ON per.id=p.integrante_id
    JOIN iglesia.saldo_participante sp ON sp.id=p.id
    WHERE p.inscripcion_id IS NULL
      AND (p.creado AT TIME ZONE 'America/Bogota')::date BETWEEN $1 AND $2
  ) z$q$;
 ELSIF p_tipo='ministerios' THEN
  consulta := $q$SELECT row_number() over (ORDER BY count(DISTINCT im.integrante_id) DESC) orden,
   m.nombre AS ministerio,
   count(DISTINCT im.integrante_id) AS integrantes
   FROM iglesia.ministerio m LEFT JOIN iglesia.integrante_ministerio im ON im.ministerio_id=m.id
   GROUP BY m.id$q$;
 ELSIF p_tipo='cumpleanos' THEN
  consulta := $q$SELECT row_number() over (ORDER BY extract(month from p.nacimiento),
    extract(day from p.nacimiento),p.id) orden,
   concat_ws(' ',p.nombres,p.apellidos) AS integrante,
   (ARRAY['Enero','Febrero','Marzo','Abril','Mayo','Junio','Julio','Agosto',
      'Septiembre','Octubre','Noviembre','Diciembre'])
      [extract(month from p.nacimiento)::integer] AS mes,
   extract(day from p.nacimiento)::integer AS dia
   FROM iglesia.persona p JOIN iglesia.integrante i ON i.id=p.id
   WHERE i.estado='activo' AND NOT i.tratamiento_restringido$q$;
 ELSIF p_tipo='importaciones' THEN
  consulta := $q$SELECT row_number() over (ORDER BY l.creado DESC,l.id DESC) orden,
   l.id,l.tipo,l.estado,l.creado,l.confirmado,
   (SELECT count(*) FROM iglesia.lote_fila f WHERE f.lote_id=l.id) AS filas
   FROM iglesia.lote l WHERE (l.creado AT TIME ZONE 'America/Bogota')::date BETWEEN $1 AND $2$q$;
 ELSE
  RAISE EXCEPTION 'reporte_no_disponible' USING ERRCODE='22023';
 END IF;
 -- La zona procede de la instancia, no de los parámetros del usuario.
 consulta := replace(consulta, '''America/Bogota''', quote_literal(zona));
 -- El orden es estable entre páginas; nunca añadir datos identificatorios innecesarios.
 EXECUTE format($fmt$
  WITH datos AS (%s),
  filtrados AS (
    SELECT * FROM datos d
    WHERE nullif(btrim($5::text),'') IS NULL OR
      translate(lower(to_jsonb(d)::text),'áéíóúüñ','aeiouun')
      LIKE '%%' || translate(lower(btrim($5::text)),'áéíóúüñ','aeiouun') || '%%'
  )
  SELECT jsonb_build_object(
    'total',(SELECT count(*) FROM filtrados),
    'items',coalesce((SELECT jsonb_agg(to_jsonb(t)-'orden' ORDER BY orden)
      FROM (SELECT * FROM filtrados ORDER BY orden LIMIT $3 OFFSET $4) t),'[]'::jsonb))
 $fmt$,consulta)
 INTO resultado USING p_desde,p_hasta,p_limite,p_offset,p_busqueda,p_categoria;
 RETURN resultado;
END $$;
COMMIT;
