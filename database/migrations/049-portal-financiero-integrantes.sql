BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- RF-048/049: sólo la capa de acceso tiene permisos sobre datos personales.
-- La sesión es independiente de la sesión administrativa y caduca en BD.
CREATE OR REPLACE FUNCTION acceso.abrir_consulta_integrante(
 p_hash text,p_tipo bigint,p_documento text,p_edad integer)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE persona_id bigint;
BEGIN
 IF p_hash IS NULL OR length(p_hash)<>64 OR p_documento IS NULL
    OR length(p_documento) NOT BETWEEN 1 AND 80 OR p_tipo IS NULL
    OR p_edad NOT BETWEEN 14 AND 21 THEN RETURN false; END IF;
 SELECT p.id INTO persona_id
 FROM iglesia.persona p
 JOIN iglesia.tipo_documento d ON d.id=p.tipo_documento_id AND d.activo
 JOIN iglesia.integrante i ON i.id=p.id
 WHERE d.id=p_tipo AND p.documento=p_documento
   AND i.estado IN ('activo','retirado') AND NOT i.tratamiento_restringido
   AND p.nacimiento<=((clock_timestamp() AT TIME ZONE
     (SELECT zona_horaria FROM iglesia.instancia WHERE id=1))::date
     -make_interval(years=>p_edad))::date
   AND (SELECT c.estado FROM iglesia.consentimiento c
        WHERE c.integrante_id=i.id ORDER BY c.fecha DESC,c.id DESC LIMIT 1)='aceptado'
 LIMIT 1;
 IF persona_id IS NULL THEN RETURN false; END IF;
 INSERT INTO iglesia.sesion(integrante_id,hash_token,ultima_actividad,vence)
 VALUES(persona_id,p_hash,clock_timestamp(),clock_timestamp()+interval '10 minutes');
 RETURN true;
END $$;

CREATE OR REPLACE FUNCTION acceso.integrante_de_consulta(p_hash text,p_renovar boolean DEFAULT false)
RETURNS bigint LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE member_id bigint; instante timestamptz:=clock_timestamp();
BEGIN
 SELECT s.integrante_id INTO member_id
 FROM iglesia.sesion s
 JOIN iglesia.integrante i ON i.id=s.integrante_id
 JOIN iglesia.persona p ON p.id=i.id
 WHERE s.hash_token=p_hash AND s.usuario_id IS NULL AND s.revocada IS NULL
   AND s.vence>instante AND s.ultima_actividad>instante-interval '10 minutes'
   AND i.estado IN ('activo','retirado') AND NOT i.tratamiento_restringido
   AND (SELECT c.estado FROM iglesia.consentimiento c WHERE c.integrante_id=i.id
        ORDER BY c.fecha DESC,c.id DESC LIMIT 1)='aceptado'
   AND p.nacimiento<=((instante AT TIME ZONE
     (SELECT zona_horaria FROM iglesia.instancia WHERE id=1))::date
     -make_interval(years=>18))::date;
 IF member_id IS NULL THEN
   RAISE EXCEPTION 'sesion_consulta_expirada' USING ERRCODE='42501';
 END IF;
 IF p_renovar THEN
  UPDATE iglesia.sesion SET ultima_actividad=instante,vence=instante+interval '10 minutes'
  WHERE hash_token=p_hash AND revocada IS NULL
    AND ultima_actividad>instante-interval '10 minutes' AND vence>instante;
  IF NOT FOUND THEN RAISE EXCEPTION 'sesion_consulta_expirada' USING ERRCODE='42501'; END IF;
 END IF;
 RETURN member_id;
END $$;

CREATE OR REPLACE FUNCTION acceso.cerrar_consulta_integrante(p_hash text)
RETURNS void LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
 UPDATE iglesia.sesion SET revocada=clock_timestamp()
 WHERE hash_token=p_hash AND usuario_id IS NULL AND revocada IS NULL
$$;

CREATE OR REPLACE FUNCTION acceso.sesion_consulta_integrante(p_hash text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE member_id bigint;
BEGIN
 member_id:=acceso.integrante_de_consulta(p_hash,false);
 RETURN (SELECT jsonb_build_object('nombre',concat_ws(' ',p.nombres,p.apellidos),
     'vence_en',s.vence)
   FROM iglesia.persona p JOIN iglesia.sesion s ON s.integrante_id=p.id
   WHERE p.id=member_id AND s.hash_token=p_hash);
END $$;

-- No hay identificador externo; todo parte del integrante asociado al token.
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
       r.descripcion,c.nombre AS categoria,r.estado,r.modalidad,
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

-- Mis abonos: movimientos que afectan un compromiso propio.
-- Mis aportes: el pagador real, nunca el usuario registrador.
-- Datos de terceros omitidos deliberadamente.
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
       WHEN m.beneficiario_id=member_id THEN 'Mi compromiso'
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

REVOKE ALL ON FUNCTION acceso.abrir_consulta_integrante(text,bigint,text,integer),
 acceso.integrante_de_consulta(text,boolean),
 acceso.cerrar_consulta_integrante(text),
 acceso.sesion_consulta_integrante(text),
 acceso.resumen_consulta_integrante(text),
 acceso.movimientos_consulta_integrante(text,text,date,date,text,text,bigint,integer,integer)
 FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.abrir_consulta_integrante(text,bigint,text,integer),
 acceso.integrante_de_consulta(text,boolean),
 acceso.cerrar_consulta_integrante(text),
 acceso.sesion_consulta_integrante(text),
 acceso.resumen_consulta_integrante(text),
 acceso.movimientos_consulta_integrante(text,text,date,date,text,text,bigint,integer,integer)
 TO abonos_app;
COMMIT;
