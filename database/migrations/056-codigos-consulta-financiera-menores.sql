BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Código de capacidad limitado a UN menor y UN uso. No se reciclan códigos
-- generales de inscripción. Solo Pastoral crea y revoca.
CREATE TABLE IF NOT EXISTS iglesia.codigo_consulta_menor (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 integrante_id bigint NOT NULL REFERENCES iglesia.integrante(id),
 hash_codigo text UNIQUE NOT NULL CHECK(hash_codigo ~ '^[0-9a-f]{64}$'),
 inicio timestamptz NOT NULL,
 fin timestamptz NOT NULL,
 usos integer NOT NULL DEFAULT 0 CHECK(usos BETWEEN 0 AND 1),
 revocado timestamptz,
 creador_id bigint NOT NULL REFERENCES iglesia.usuario(id),
 creado timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(fin>inicio)
);
CREATE INDEX IF NOT EXISTS codigo_consulta_menor_integrante ON iglesia.codigo_consulta_menor(integrante_id);

CREATE TABLE IF NOT EXISTS iglesia.sesion_codigo_menor (
 hash_sesion text PRIMARY KEY REFERENCES iglesia.sesion(hash_token),
 codigo_id bigint NOT NULL REFERENCES iglesia.codigo_consulta_menor(id)
);
CREATE INDEX IF NOT EXISTS sesion_codigo_menor_codigo ON iglesia.sesion_codigo_menor(codigo_id);

CREATE OR REPLACE FUNCTION acceso.menor_elegible_consulta(p_integrante bigint,p_edad integer)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT EXISTS (
   SELECT 1 FROM iglesia.persona p
   JOIN iglesia.integrante i ON i.id=p.id
   WHERE p.id=p_integrante
     AND i.estado IN ('activo','retirado') AND NOT i.tratamiento_restringido
     AND p.nacimiento >
       ( (clock_timestamp() AT TIME ZONE
           (SELECT zona_horaria FROM iglesia.instancia WHERE id=1))::date
         -make_interval(years=>p_edad))::date
     AND (SELECT c.estado FROM iglesia.consentimiento c
          WHERE c.integrante_id=i.id ORDER BY c.fecha DESC,c.id DESC LIMIT 1)='aceptado'
     AND EXISTS (
       SELECT 1 FROM iglesia.consentimiento c
       JOIN iglesia.validacion_menor v ON v.consentimiento_id=c.id
       WHERE c.integrante_id=i.id AND c.estado='aceptado'
         AND c.representante_documento IS NOT NULL
         AND c.id=(SELECT c2.id FROM iglesia.consentimiento c2
                   WHERE c2.integrante_id=i.id ORDER BY c2.fecha DESC,c2.id DESC LIMIT 1)
         AND v.id=(SELECT v2.id FROM iglesia.validacion_menor v2
                   WHERE v2.consentimiento_id=c.id ORDER BY v2.fecha DESC,v2.id DESC LIMIT 1)
         AND v.resultado='aprobado'
         AND coalesce(v.comprobada_representacion,false)
         AND coalesce(v.comprobada_autorizacion,false)
     )
 )
$$;

CREATE OR REPLACE FUNCTION acceso.crear_codigo_consulta_menor(
 p_sesion text,p_tipo bigint,p_documento text,p_hash text,
 p_inicio timestamptz,p_fin timestamptz,p_edad integer)
RETURNS bigint LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; menor_id bigint; result bigint;
BEGIN
 SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF p_hash IS NULL OR p_hash !~ '^[0-9a-f]{64}$'
    OR p_tipo IS NULL OR length(coalesce(p_documento,'')) NOT BETWEEN 1 AND 80
    OR p_inicio IS NULL OR p_fin IS NULL OR p_inicio>=p_fin
    OR p_fin<=clock_timestamp() OR p_fin>clock_timestamp()+interval '7 days'
    OR p_edad NOT BETWEEN 14 AND 21 THEN RETURN -1; END IF;
 SELECT p.id INTO menor_id FROM iglesia.persona p
 JOIN iglesia.tipo_documento t ON t.id=p.tipo_documento_id AND t.activo
 WHERE p.tipo_documento_id=p_tipo AND p.documento=p_documento LIMIT 1;
 IF menor_id IS NULL OR NOT acceso.menor_elegible_consulta(menor_id,p_edad) THEN
   RETURN -2;
 END IF;
 INSERT INTO iglesia.codigo_consulta_menor(
   integrante_id,hash_codigo,inicio,fin,creador_id)
 VALUES(menor_id,p_hash,p_inicio,p_fin,actor.id) RETURNING id INTO result;
 INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,
   despues,origen,resultado,correlacion)
 VALUES(actor.id,actor.rol,'codigos','crear_codigo_consulta_menor','codigo_consulta_menor',
   result::text,jsonb_build_object('integrante_id',menor_id,'fin',p_fin,'limite',1),
   'web','exito',gen_random_uuid());
 RETURN result;
END $$;

CREATE OR REPLACE FUNCTION acceso.listar_codigos_consulta_menor(
 p_sesion text,p_limite integer,p_offset integer)
RETURNS TABLE(id bigint,integrante_id bigint,nombre text,documento text,
  inicio timestamptz,fin timestamptz,usos integer,revocado timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF p_limite NOT BETWEEN 1 AND 50 OR p_offset NOT BETWEEN 0 AND 1000000 THEN
   RAISE EXCEPTION 'parametros_invalidos' USING ERRCODE='22023';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol='pastoral')
 THEN RAISE EXCEPTION 'acceso_denegado' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT c.id,c.integrante_id,concat_ws(' ',p.nombres,p.apellidos),
     p.documento,c.inicio,c.fin,c.usos,c.revocado
 FROM iglesia.codigo_consulta_menor c JOIN iglesia.persona p ON p.id=c.integrante_id
 ORDER BY c.id DESC LIMIT p_limite OFFSET p_offset;
END $$;

CREATE OR REPLACE FUNCTION acceso.revocar_codigo_consulta_menor(
 p_sesion text,p_id bigint,p_motivo text)
RETURNS text LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; r timestamptz;
BEGIN
 SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
 IF NOT FOUND THEN RETURN 'denegado'; END IF;
 IF length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 1 AND 1000 THEN RETURN 'invalidos'; END IF;
 SELECT revocado INTO r FROM iglesia.codigo_consulta_menor WHERE id=p_id FOR UPDATE;
 IF NOT FOUND THEN RETURN 'no_encontrado'; END IF;
 IF r IS NOT NULL THEN RETURN 'ok'; END IF;
 UPDATE iglesia.codigo_consulta_menor SET revocado=clock_timestamp() WHERE id=p_id;
 UPDATE iglesia.sesion SET revocada=clock_timestamp()
 WHERE hash_token IN (SELECT hash_sesion FROM iglesia.sesion_codigo_menor WHERE codigo_id=p_id)
   AND revocada IS NULL;
 INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,motivo,
    origen,resultado,correlacion)
 VALUES(actor.id,actor.rol,'codigos','revocar_codigo_consulta_menor',
   'codigo_consulta_menor',p_id::text,p_motivo,'web','exito',gen_random_uuid());
 RETURN 'ok';
END $$;

-- Mantener intacto el acceso de adultos. Menores: documento + código
-- asociado a SU registro y autorización pastoral previamente validada.
CREATE OR REPLACE FUNCTION acceso.abrir_consulta_menor(
 p_hash_sesion text,p_tipo bigint,p_documento text,p_hash_codigo text,p_edad integer)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE menor_id bigint; code_id bigint; now_at timestamptz:=clock_timestamp();
BEGIN
 IF p_hash_sesion !~ '^[0-9a-f]{64}$'
    OR p_hash_codigo !~ '^[0-9a-f]{64}$'
    OR p_tipo IS NULL OR length(coalesce(p_documento,'')) NOT BETWEEN 1 AND 80
    OR p_edad NOT BETWEEN 14 AND 21 THEN RETURN false; END IF;
 SELECT p.id INTO menor_id FROM iglesia.persona p
 JOIN iglesia.tipo_documento d ON d.id=p.tipo_documento_id AND d.activo
 WHERE p.tipo_documento_id=p_tipo AND p.documento=p_documento LIMIT 1;
 IF menor_id IS NULL OR NOT acceso.menor_elegible_consulta(menor_id,p_edad) THEN RETURN false; END IF;
 SELECT c.id INTO code_id FROM iglesia.codigo_consulta_menor c
 WHERE c.integrante_id=menor_id AND c.hash_codigo=p_hash_codigo
   AND c.inicio<=now_at AND c.fin>now_at AND c.revocado IS NULL AND c.usos=0
 FOR UPDATE;
 IF code_id IS NULL THEN RETURN false; END IF;
 UPDATE iglesia.codigo_consulta_menor SET usos=1 WHERE id=code_id;
 INSERT INTO iglesia.sesion(integrante_id,hash_token,ultima_actividad,vence)
 VALUES(menor_id,p_hash_sesion,now_at,now_at+interval '10 minutes');
 INSERT INTO iglesia.sesion_codigo_menor(hash_sesion,codigo_id) VALUES(p_hash_sesion,code_id);
 RETURN true;
END $$;

-- Sólo se aceptan sesiones de menores emitidas con un código válido.
-- La revocación y el consentimiento se revalidan en cada consulta.
CREATE OR REPLACE FUNCTION acceso.integrante_de_consulta(
 p_hash text,p_renovar boolean DEFAULT false)
RETURNS bigint LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE member_id bigint; instante timestamptz:=clock_timestamp();
BEGIN
 SELECT s.integrante_id INTO member_id
 FROM iglesia.sesion s
 JOIN iglesia.integrante i ON i.id=s.integrante_id
 JOIN iglesia.persona p ON p.id=i.id
 LEFT JOIN iglesia.sesion_codigo_menor sm ON sm.hash_sesion=s.hash_token
 LEFT JOIN iglesia.codigo_consulta_menor cm ON cm.id=sm.codigo_id
 WHERE s.hash_token=p_hash AND s.usuario_id IS NULL AND s.revocada IS NULL
   AND s.vence>instante AND s.ultima_actividad>instante-interval '10 minutes'
   AND i.estado IN ('activo','retirado') AND NOT i.tratamiento_restringido
   AND (SELECT c.estado FROM iglesia.consentimiento c WHERE c.integrante_id=i.id
       ORDER BY c.fecha DESC,c.id DESC LIMIT 1)='aceptado'
   AND (
     (p.nacimiento<=((instante AT TIME ZONE
       (SELECT zona_horaria FROM iglesia.instancia WHERE id=1))::date
        -make_interval(years=>18))::date AND sm.hash_sesion IS NULL)
     OR
     (sm.hash_sesion IS NOT NULL AND cm.integrante_id=i.id
       AND cm.revocado IS NULL AND cm.fin>instante
       AND acceso.menor_elegible_consulta(i.id,18))
   );
 IF member_id IS NULL THEN
   RAISE EXCEPTION 'sesion_consulta_expirada' USING ERRCODE='42501';
 END IF;
 IF p_renovar THEN
   UPDATE iglesia.sesion SET ultima_actividad=instante,
      vence=least(instante+interval '10 minutes',
        coalesce((SELECT c.fin FROM iglesia.sesion_codigo_menor sc
                  JOIN iglesia.codigo_consulta_menor c ON c.id=sc.codigo_id
                  WHERE sc.hash_sesion=p_hash),
                instante+interval '10 minutes'))
   WHERE hash_token=p_hash AND revocada IS NULL
     AND ultima_actividad>instante-interval '10 minutes' AND vence>instante;
   IF NOT FOUND THEN RAISE EXCEPTION 'sesion_consulta_expirada' USING ERRCODE='42501'; END IF;
 END IF;
 RETURN member_id;
END $$;

REVOKE ALL ON TABLE iglesia.codigo_consulta_menor,iglesia.sesion_codigo_menor FROM PUBLIC;
REVOKE ALL ON FUNCTION acceso.menor_elegible_consulta(bigint,integer),
 acceso.crear_codigo_consulta_menor(text,bigint,text,text,timestamptz,timestamptz,integer),
 acceso.listar_codigos_consulta_menor(text,integer,integer),
 acceso.revocar_codigo_consulta_menor(text,bigint,text),
 acceso.abrir_consulta_menor(text,bigint,text,text,integer)
 FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
 acceso.crear_codigo_consulta_menor(text,bigint,text,text,timestamptz,timestamptz,integer),
 acceso.listar_codigos_consulta_menor(text,integer,integer),
 acceso.revocar_codigo_consulta_menor(text,bigint,text),
 acceso.abrir_consulta_menor(text,bigint,text,text,integer)
 TO abonos_app;
COMMIT;
