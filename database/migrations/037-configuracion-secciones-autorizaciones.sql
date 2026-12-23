BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Actualizaciones por sección; no leen ni escriben otras secciones.
CREATE OR REPLACE FUNCTION acceso.actualizar_institucion_seccion(
  p_sesion text, p_seccion text, p_datos jsonb
) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE
  actor record;
  anterior jsonb;
  siguiente jsonb;
BEGIN
  SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
  IF NOT FOUND THEN RETURN 'denegado'; END IF;
  IF p_seccion NOT IN ('informacion','horarios','colores') THEN RETURN 'seccion_invalida'; END IF;
  PERFORM pg_advisory_xact_lock(87104);
  SELECT jsonb_build_object('nombre',nombre,'contacto',contacto,'horarios',horarios,'colores',colores)
    INTO anterior FROM iglesia.instancia WHERE id=1 FOR UPDATE;
  IF NOT FOUND THEN RETURN 'sin_instancia'; END IF;
  IF p_seccion = 'informacion' THEN
    UPDATE iglesia.instancia SET nombre=p_datos->>'nombre',
      contacto=coalesce(contacto,'{}'::jsonb) || jsonb_build_object(
        'direccion',p_datos->'direccion', 'correo',p_datos->'correo','telefono',p_datos->'telefono')
      WHERE id=1;
  ELSIF p_seccion = 'horarios' THEN
    UPDATE iglesia.instancia SET horarios=coalesce(
      (SELECT jsonb_agg(jsonb_build_object('texto',v) ORDER BY ord)
       FROM jsonb_array_elements_text(p_datos->'horarios') WITH ORDINALITY AS valores(v,ord)),
      '[]'::jsonb
    ) WHERE id=1;
  ELSE
    UPDATE iglesia.instancia SET colores=coalesce(colores,'{}'::jsonb) || jsonb_build_object(
      'principal',p_datos->'color_principal','secundario',p_datos->'color_secundario')
      WHERE id=1;
  END IF;
  SELECT jsonb_build_object('nombre',nombre,'contacto',contacto,'horarios',horarios,'colores',colores)
    INTO siguiente FROM iglesia.instancia WHERE id=1;
  IF anterior IS DISTINCT FROM siguiente THEN
    INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,antes,despues,origen,resultado,correlacion)
    VALUES (actor.id,actor.rol,'configuracion','actualizar_institucion_'||p_seccion,'instancia','1',
      anterior,siguiente,'web','exito',gen_random_uuid());
  END IF;
  RETURN 'ok';
END $$;

-- Consultar autorizaciones ya aprobadas sin exponer solicitudes restringidas.
CREATE OR REPLACE FUNCTION acceso.listar_autorizaciones_menor(
 p_sesion text,p_limite int,p_offset int,p_zona_default text
) RETURNS TABLE (
 id bigint, integrante_id bigint, nombre text, edad int, representante text,
 representante_relacion text, autorizada timestamptz, ultimo_resultado text
) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT c.id,p.id,concat_ws(' ',p.nombres,p.apellidos),
   extract(year FROM age((statement_timestamp() AT TIME ZONE
     coalesce((SELECT zona_horaria FROM iglesia.instancia WHERE id=1),p_zona_default))::date,p.nacimiento))::int,
   c.representante_nombre,c.representante_relacion,c.fecha,'aprobado'::text
 FROM iglesia.integrante i JOIN iglesia.persona p ON p.id=i.id
 JOIN LATERAL (
    SELECT x.* FROM iglesia.consentimiento x
    WHERE x.integrante_id=i.id ORDER BY x.id DESC LIMIT 1
 ) c ON true
 JOIN iglesia.validacion_menor v ON v.consentimiento_id=c.id AND v.resultado='aprobado'
 WHERE i.estado='activo' AND NOT i.tratamiento_restringido AND c.estado='aceptado'
   AND c.representante_documento IS NOT NULL
   AND EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol IN ('pastoral','operador'))
 ORDER BY c.id DESC LIMIT p_limite OFFSET p_offset
$$;

-- Restrict the duplicate check to an authorized operational session.
CREATE OR REPLACE FUNCTION acceso.solicitud_menor_existente(p_sesion text,p_documento text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT EXISTS (
   SELECT 1 FROM iglesia.persona p JOIN iglesia.integrante i ON i.id=p.id
   JOIN iglesia.consentimiento c ON c.integrante_id=i.id
   WHERE p.documento=p_documento AND i.estado='pendiente' AND c.estado='aceptado'
     AND NOT i.tratamiento_restringido
     AND EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol IN ('pastoral','operador'))
 )
$$;

REVOKE ALL ON FUNCTION acceso.actualizar_institucion_seccion(text,text,jsonb),
 acceso.listar_autorizaciones_menor(text,int,int,text),
 acceso.solicitud_menor_existente(text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.actualizar_institucion_seccion(text,text,jsonb),
 acceso.listar_autorizaciones_menor(text,int,int,text),
 acceso.solicitud_menor_existente(text,text) TO abonos_app;
COMMIT;
