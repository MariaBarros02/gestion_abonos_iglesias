BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Permitir códigos de alcance general sin retirar ni modificar códigos
-- individuales existentes. El control por documento y consentimiento permanece.
ALTER TABLE iglesia.codigo_consulta_menor
  ALTER COLUMN integrante_id DROP NOT NULL;
ALTER TABLE iglesia.codigo_consulta_menor
  ADD COLUMN IF NOT EXISTS alcance text NOT NULL DEFAULT 'individual',
  ADD COLUMN IF NOT EXISTS limite integer NOT NULL DEFAULT 1;
ALTER TABLE iglesia.codigo_consulta_menor
  DROP CONSTRAINT IF EXISTS codigo_consulta_menor_usos_check;
ALTER TABLE iglesia.codigo_consulta_menor
  DROP CONSTRAINT IF EXISTS codigo_consulta_menor_alcance_valido;
ALTER TABLE iglesia.codigo_consulta_menor
  ADD CONSTRAINT codigo_consulta_menor_alcance_valido
  CHECK (
    ((alcance='individual' AND integrante_id IS NOT NULL AND limite=1)
      OR (alcance='general' AND integrante_id IS NULL AND limite BETWEEN 1 AND 200))
    AND usos >= 0 AND usos <= limite
  );

CREATE OR REPLACE FUNCTION acceso.crear_codigo_consulta_menor_general(
 p_sesion text,p_hash text,p_inicio timestamptz,p_fin timestamptz,p_limite integer)
RETURNS bigint LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; new_id bigint;
BEGIN
 SELECT * INTO actor FROM acceso.actor_operativo(p_sesion, ARRAY['pastoral']);
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF p_hash IS NULL OR p_hash !~ '^[0-9a-f]{64}$'
   OR p_inicio IS NULL OR p_fin IS NULL OR p_inicio>=p_fin
   OR p_fin<=clock_timestamp() OR p_fin>clock_timestamp()+interval '24 hours'
   OR p_limite NOT BETWEEN 1 AND 200 THEN
   RETURN -1;
 END IF;
 INSERT INTO iglesia.codigo_consulta_menor(
   integrante_id,hash_codigo,inicio,fin,creador_id,alcance,limite)
 VALUES(NULL,p_hash,p_inicio,p_fin,actor.id,'general',p_limite)
 RETURNING id INTO new_id;
 INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,
   despues,origen,resultado,correlacion)
 VALUES(actor.id,actor.rol,'codigos','crear_codigo_consulta_menores',
   'codigo_consulta_menor',new_id::text,
   jsonb_build_object('alcance','general','fin',p_fin,'limite',p_limite),
   'web','exito',gen_random_uuid());
 RETURN new_id;
END $$;

-- El listado es el mismo, pero muestra correctamente los códigos generales.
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
 RETURN QUERY
 SELECT c.id,c.integrante_id,
   CASE WHEN c.alcance='general' THEN 'Todos los menores autorizados'::text
        ELSE concat_ws(' ',p.nombres,p.apellidos) END,
   coalesce(p.documento,''),c.inicio,c.fin,c.usos,c.revocado
 FROM iglesia.codigo_consulta_menor c
 LEFT JOIN iglesia.persona p ON p.id=c.integrante_id
 ORDER BY c.id DESC LIMIT p_limite OFFSET p_offset;
END $$;

-- Un código general es reutilizable dentro de su máximo de consultas; cada
-- sesión sigue asociada al integrante consultado, no a todos los menores.
CREATE OR REPLACE FUNCTION acceso.abrir_consulta_menor(
 p_hash_sesion text,p_tipo bigint,p_documento text,p_hash_codigo text,p_edad integer)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE menor_id bigint; code_id bigint; now_at timestamptz:=clock_timestamp();
BEGIN
 IF p_hash_sesion !~ '^[0-9a-f]{64}$'
    OR p_hash_codigo !~ '^[0-9a-f]{64}$'
    OR p_tipo IS NULL OR length(coalesce(p_documento,'')) NOT BETWEEN 1 AND 80
    OR p_edad NOT BETWEEN 14 AND 21 THEN RETURN false; END IF;
 SELECT p.id INTO menor_id
 FROM iglesia.persona p
 JOIN iglesia.tipo_documento d ON d.id=p.tipo_documento_id AND d.activo
 WHERE p.tipo_documento_id=p_tipo AND p.documento=p_documento LIMIT 1;
 IF menor_id IS NULL OR NOT acceso.menor_elegible_consulta(menor_id,p_edad)
 THEN RETURN false; END IF;
 SELECT c.id INTO code_id FROM iglesia.codigo_consulta_menor c
 WHERE (c.integrante_id=menor_id AND c.alcance='individual'
       OR c.integrante_id IS NULL AND c.alcance='general')
   AND c.hash_codigo=p_hash_codigo
   AND c.inicio<=now_at AND c.fin>now_at
   AND c.revocado IS NULL AND c.usos<c.limite
 FOR UPDATE;
 IF code_id IS NULL THEN RETURN false; END IF;
 UPDATE iglesia.codigo_consulta_menor SET usos=usos+1 WHERE id=code_id;
 INSERT INTO iglesia.sesion(integrante_id,hash_token,ultima_actividad,vence)
 VALUES(menor_id,p_hash_sesion,now_at,
    least(now_at+interval '10 minutes',
      (SELECT fin FROM iglesia.codigo_consulta_menor WHERE id=code_id)));
 INSERT INTO iglesia.sesion_codigo_menor(hash_sesion,codigo_id)
 VALUES(p_hash_sesion,code_id);
 RETURN true;
END $$;

-- Revalidación del consentimiento y de la aprobación pastoral en cada operación.
-- La cookie de consulta no puede acceder a movimientos de otro integrante.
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
     (sm.hash_sesion IS NOT NULL
       AND (cm.integrante_id=i.id AND cm.alcance='individual'
            OR cm.alcance='general' AND cm.integrante_id IS NULL)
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
   IF NOT FOUND THEN
     RAISE EXCEPTION 'sesion_consulta_expirada' USING ERRCODE='42501';
   END IF;
 END IF;
 RETURN member_id;
END $$;

REVOKE ALL ON FUNCTION
 acceso.crear_codigo_consulta_menor_general(text,text,timestamptz,timestamptz,integer)
 FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
 acceso.crear_codigo_consulta_menor_general(text,text,timestamptz,timestamptz,integer)
 TO abonos_app;
COMMIT;
