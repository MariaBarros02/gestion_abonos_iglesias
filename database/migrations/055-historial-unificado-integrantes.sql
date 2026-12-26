BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- RF-048/049: un registro por movimiento real; relaciones alternativas
-- por EXISTS, nunca UNION por rol ni JOIN contra participantes multiplicadores.
-- El hash de sesión es la única fuente de identidad autorizada.
CREATE OR REPLACE FUNCTION acceso.movimientos_unificados_integrante(
 p_hash text,p_desde date,p_hasta date,p_busqueda text,
 p_tipo text,p_naturaleza text,p_limite integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog AS $$
DECLARE
 member_id bigint;
 result jsonb;
 zona text;
BEGIN
 member_id := acceso.integrante_de_consulta(p_hash,true);
 IF p_limite NOT BETWEEN 1 AND 10 OR p_offset NOT BETWEEN 0 AND 1000000
    OR length(coalesce(p_busqueda,'')) > 120
    OR coalesce(p_tipo,'') NOT IN ('','abono','anulacion','devolucion','traslado_salida','traslado_entrada')
    OR coalesce(p_naturaleza,'') NOT IN ('','propio','recibido','para_otros','voluntario')
    OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde > p_hasta)
 THEN
   RAISE EXCEPTION 'parametros_invalidos' USING ERRCODE='22023';
 END IF;
 SELECT zona_horaria INTO zona FROM iglesia.instancia WHERE id=1;
 WITH vinculados AS (
   SELECT m.id,m.tipo,m.monto,m.moneda,m.reemplaza_id,
      mp.nombre AS metodo,
      r.nombre AS recaudo,
      coalesce(ev.nombre,r.nombre) AS nombre,
      coalesce(m.fecha_recepcion,(m.efectivo AT TIME ZONE zona)::date,
        (m.recepcion_original AT TIME ZONE zona)::date) AS fecha,
      m.efectivo AS instante,
      m.registrado,
      CASE
        WHEN m.pagador_id=member_id AND
          (m.beneficiario_id=member_id OR EXISTS(
             SELECT 1 FROM iglesia.participante p
             WHERE p.id=m.participante_id AND p.integrante_id=member_id))
          THEN 'propio'
        WHEN m.pagador_id=member_id AND m.beneficiario_id IS NULL AND m.participante_id IS NULL
          THEN 'voluntario'
        WHEN m.pagador_id=member_id THEN 'para_otros'
        ELSE 'recibido'
      END AS naturaleza,
      CASE
        WHEN m.tipo='abono' AND m.reemplaza_id IS NOT NULL THEN 'Corregido'
        WHEN m.tipo='abono' THEN 'Aplicado'
        WHEN m.tipo='anulacion' THEN 'Anulado'
        WHEN m.tipo='devolucion' THEN 'Devuelto'
        ELSE 'Trasladado'
      END AS estado,
      CASE WHEN m.tipo='abono' AND m.reemplaza_id IS NOT NULL
        THEN 'Abono corregido' ELSE replace(initcap(replace(m.tipo,'_',' ')),'  ',' ') END
        AS tipo_visible
   FROM iglesia.movimiento m
   JOIN iglesia.recaudo r ON r.id=m.recaudo_id
   LEFT JOIN iglesia.medio_pago mp ON mp.id=m.medio_id
   LEFT JOIN LATERAL (
      SELECT e.nombre FROM iglesia.evento e WHERE e.recaudo_id=r.id
      ORDER BY e.id DESC LIMIT 1
   ) ev ON true
   WHERE m.pagador_id=member_id OR m.beneficiario_id=member_id OR
     EXISTS(SELECT 1 FROM iglesia.participante p
            WHERE p.id=m.participante_id AND p.integrante_id=member_id)
 ), filtrados AS (
   SELECT id,tipo,monto,moneda,metodo,recaudo,nombre,fecha,
     naturaleza,estado,tipo_visible,instante,registrado
   FROM vinculados v
   WHERE (p_desde IS NULL OR v.fecha >= p_desde)
     AND (p_hasta IS NULL OR v.fecha <= p_hasta)
     AND (coalesce(p_tipo,'')='' OR v.tipo=p_tipo)
     AND (coalesce(p_naturaleza,'')='' OR v.naturaleza=p_naturaleza)
     AND (coalesce(p_busqueda,'')='' OR
       strpos(
         translate(lower(concat_ws(' ',v.nombre,v.recaudo,v.tipo_visible,v.estado,
           CASE v.naturaleza
             WHEN 'propio' THEN 'Abono propio'
             WHEN 'recibido' THEN 'Aporte recibido'
             WHEN 'para_otros' THEN 'Aporte para otra persona'
             ELSE 'Aporte voluntario' END)),
           'áéíóúüñ','aeiouun'),
         translate(lower(trim(p_busqueda)),'áéíóúüñ','aeiouun'))>0)
 ), pagina AS (
   SELECT id,tipo,monto,moneda,metodo,recaudo,nombre,fecha,
     naturaleza,estado,tipo_visible,instante,registrado
   FROM filtrados
   ORDER BY fecha DESC NULLS LAST,instante DESC NULLS LAST,registrado DESC,id DESC
   LIMIT p_limite OFFSET p_offset
 )
 SELECT jsonb_build_object(
   'total',(SELECT count(*) FROM filtrados),
   'items',coalesce((SELECT jsonb_agg(
     to_jsonb(p)-'instante'-'registrado'
     ORDER BY p.fecha DESC NULLS LAST,p.instante DESC NULLS LAST,
       p.registrado DESC,p.id DESC)
     FROM pagina p),'[]'::jsonb))
 INTO result;
 RETURN result;
END $$;

REVOKE ALL ON FUNCTION acceso.movimientos_unificados_integrante(
 text,date,date,text,text,text,integer,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.movimientos_unificados_integrante(
 text,date,date,text,text,text,integer,integer) TO abonos_app;
COMMIT;
