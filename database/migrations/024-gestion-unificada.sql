BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- A single pastoral listing, while preserving the existing event and fund records.
CREATE OR REPLACE FUNCTION acceso.listar_actividades(p_sesion text,p_limite int,p_offset int)
RETURNS TABLE(item jsonb) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT x.item FROM (
    SELECT to_jsonb(e) || jsonb_build_object('tipo','evento','recaudo',r.nombre,
      'inscritos',(SELECT count(*) FROM iglesia.inscripcion i WHERE i.evento_id=e.id AND i.estado='activa'),
      'asegurados',(SELECT count(*) FROM iglesia.inscripcion i WHERE i.evento_id=e.id AND i.estado='activa' AND i.cupo='asegurado'),
      'temporales',(SELECT count(*) FROM iglesia.inscripcion i WHERE i.evento_id=e.id AND i.estado='activa' AND i.cupo='temporal' AND i.vence>statement_timestamp()),
      'disponibles',CASE WHEN e.capacidad IS NULL THEN NULL ELSE greatest(0,e.capacidad-
        (SELECT count(*) FROM iglesia.inscripcion i WHERE i.evento_id=e.id AND i.estado='activa'
          AND (i.cupo='asegurado' OR (i.cupo='temporal' AND i.vence>statement_timestamp())))::int) END) AS item,
      e.inicio AS orden_fecha,e.id AS orden_id
    FROM iglesia.evento e LEFT JOIN iglesia.recaudo r ON r.id=e.recaudo_id
    UNION ALL
    SELECT to_jsonb(r) || jsonb_build_object('tipo','recaudo','inscritos',
      (SELECT count(*) FROM iglesia.participante p WHERE p.recaudo_id=r.id AND p.estado='activo')),
      r.inicio,r.id
    FROM iglesia.recaudo r WHERE NOT EXISTS (SELECT 1 FROM iglesia.evento e WHERE e.recaudo_id=r.id)
  ) x
  WHERE EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol='pastoral')
  ORDER BY x.orden_fecha DESC NULLS LAST,x.orden_id DESC
  LIMIT p_limite OFFSET p_offset
$$;

CREATE OR REPLACE FUNCTION acceso.detalle_recaudo_gestion(p_sesion text,p_id bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT to_jsonb(r) FROM iglesia.recaudo r WHERE r.id=p_id
    AND EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol='pastoral')
$$;

CREATE OR REPLACE FUNCTION acceso.editar_recaudo_gestion(p_sesion text,p_id bigint,p_datos jsonb)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; anterior iglesia.recaudo%ROWTYPE;
BEGIN
  SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
  IF NOT FOUND THEN RETURN 'denegado'; END IF;
  SELECT * INTO anterior FROM iglesia.recaudo WHERE id=p_id FOR UPDATE;
  IF NOT FOUND THEN RETURN 'inexistente'; END IF;
  IF anterior.estado IN ('cancelado','cerrado','archivado') OR
     ((p_datos->>'publicado')::boolean AND (NOT (p_datos->>'publico')::boolean OR (p_datos->>'estado')<>'activo')) OR
     ((p_datos->>'estado')<>'activo' AND EXISTS (SELECT 1 FROM iglesia.evento WHERE recaudo_id=p_id))
  THEN RETURN 'estado_invalido'; END IF;
  IF NOT EXISTS (SELECT 1 FROM iglesia.categoria WHERE id=(p_datos->>'categoria_id')::bigint AND activo)
    OR ((p_datos->>'responsable_id') IS NOT NULL AND NOT EXISTS
      (SELECT 1 FROM iglesia.integrante WHERE id=(p_datos->>'responsable_id')::bigint AND estado='activo'))
  THEN RETURN 'catalogo_invalido'; END IF;
  IF EXISTS (SELECT 1 FROM iglesia.participante WHERE recaudo_id=p_id)
     AND (anterior.modalidad IS DISTINCT FROM p_datos->>'modalidad' OR
          anterior.precio IS DISTINCT FROM (p_datos->>'precio')::numeric)
  THEN RETURN 'precio_con_participantes'; END IF;
  UPDATE iglesia.recaudo SET nombre=p_datos->>'nombre',descripcion=p_datos->>'descripcion',
    imagen=coalesce(p_datos->>'imagen',imagen),categoria_id=(p_datos->>'categoria_id')::bigint,
    responsable_id=(p_datos->>'responsable_id')::bigint,modalidad=p_datos->>'modalidad',
    precio=(p_datos->>'precio')::numeric,meta=(p_datos->>'meta')::numeric,
    inicio=(p_datos->>'inicio')::timestamptz,fin=(p_datos->>'fin')::timestamptz,
    estado=p_datos->>'estado',publico=(p_datos->>'publico')::boolean,
    publicado=(p_datos->>'publicado')::boolean,permanente=(p_datos->>'permanente')::boolean
  WHERE id=p_id;
  INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,antes,despues,origen,resultado,correlacion)
  VALUES(actor.id,actor.rol,'recaudos','editar_recaudo','recaudo',p_id::text,
    jsonb_build_object('nombre',anterior.nombre,'modalidad',anterior.modalidad,'precio',anterior.precio),
    jsonb_build_object('nombre',p_datos->>'nombre','modalidad',p_datos->>'modalidad','precio',p_datos->>'precio'),
    'web','exito',gen_random_uuid());
  RETURN 'ok';
END $$;

-- Standalone collections share the public activity feed with events.
CREATE OR REPLACE VIEW portal.recaudos AS
SELECT r.id,r.nombre,r.descripcion,r.inicio,r.fin,r.imagen IS NOT NULL AS tiene_imagen,
  CASE WHEN r.modalidad='fijo' THEN r.precio END AS precio_publico
FROM iglesia.recaudo r
WHERE r.publico AND r.publicado AND r.estado='activo'
  AND (r.inicio IS NULL OR r.inicio<=statement_timestamp())
  AND (r.fin IS NULL OR r.fin>statement_timestamp())
  AND NOT EXISTS (SELECT 1 FROM iglesia.evento e WHERE e.recaudo_id=r.id);

CREATE OR REPLACE FUNCTION portal.imagen_recaudo(p_id bigint)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT r.imagen FROM iglesia.recaudo r WHERE r.id=p_id AND r.imagen IS NOT NULL
    AND r.publico AND r.publicado AND r.estado='activo'
    AND (r.inicio IS NULL OR r.inicio<=statement_timestamp())
    AND (r.fin IS NULL OR r.fin>statement_timestamp())
    AND NOT EXISTS (SELECT 1 FROM iglesia.evento e WHERE e.recaudo_id=r.id)
$$;
REVOKE ALL ON FUNCTION acceso.listar_actividades(text,int,int),acceso.detalle_recaudo_gestion(text,bigint),
  acceso.editar_recaudo_gestion(text,bigint,jsonb),portal.imagen_recaudo(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.listar_actividades(text,int,int),acceso.detalle_recaudo_gestion(text,bigint),
  acceso.editar_recaudo_gestion(text,bigint,jsonb),portal.imagen_recaudo(bigint) TO abonos_app;
COMMIT;
