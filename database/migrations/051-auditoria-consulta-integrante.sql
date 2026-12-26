BEGIN;
SELECT pg_advisory_xact_lock(87102);
-- Auditoría mínima, sin documento, identificador financiero ni token de sesión.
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
 INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,origen,resultado,correlacion)
 VALUES(NULL,'integrante','portal_integrantes','consulta_iniciada',
        'sesion_consulta','web','exito',gen_random_uuid());
 RETURN true;
END $$;
CREATE OR REPLACE FUNCTION acceso.cerrar_consulta_integrante(p_hash text)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 UPDATE iglesia.sesion SET revocada=clock_timestamp()
 WHERE hash_token=p_hash AND usuario_id IS NULL AND revocada IS NULL;
 IF FOUND THEN
   INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,origen,resultado,correlacion)
   VALUES(NULL,'integrante','portal_integrantes','consulta_finalizada',
          'sesion_consulta','web','exito',gen_random_uuid());
 END IF;
END $$;
COMMIT;
