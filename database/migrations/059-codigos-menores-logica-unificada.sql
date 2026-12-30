BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Mismos parámetros que los otros códigos: texto opcional (6-32),
-- longitud elegida en la UI, fechas del formulario, usos configurables.
-- Mantener códigos anteriores y las autorizaciones de menores existentes.
ALTER TABLE iglesia.codigo_consulta_menor
  ALTER COLUMN limite DROP NOT NULL;
ALTER TABLE iglesia.codigo_consulta_menor
  ADD COLUMN IF NOT EXISTS codigo_visible text;
ALTER TABLE iglesia.codigo_consulta_menor
  DROP CONSTRAINT IF EXISTS codigo_consulta_menor_codigo_visible_check;
ALTER TABLE iglesia.codigo_consulta_menor
  ADD CONSTRAINT codigo_consulta_menor_codigo_visible_check
  CHECK (codigo_visible IS NULL OR codigo_visible ~ '^[A-Z0-9]{6,32}$');
ALTER TABLE iglesia.codigo_consulta_menor
  DROP CONSTRAINT IF EXISTS codigo_consulta_menor_alcance_valido;
ALTER TABLE iglesia.codigo_consulta_menor
  ADD CONSTRAINT codigo_consulta_menor_alcance_valido
  CHECK (
    ((alcance='individual' AND integrante_id IS NOT NULL AND limite=1)
      OR (alcance='general' AND integrante_id IS NULL
          AND (limite IS NULL OR limite BETWEEN 1 AND 2147483647)))
    AND usos >= 0 AND (limite IS NULL OR usos <= limite)
  );

CREATE OR REPLACE FUNCTION acceso.crear_codigo_consulta_menor_general(
 p_sesion text,p_hash text,p_codigo text,p_inicio timestamptz,
 p_fin timestamptz,p_limite integer)
RETURNS bigint LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; new_id bigint;
BEGIN
 SELECT * INTO actor FROM acceso.actor_operativo(p_sesion, ARRAY['pastoral']);
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF p_codigo IS NULL OR p_codigo !~ '^[A-Z0-9]{6,32}$'
   OR p_hash IS NULL OR p_hash !~ '^[0-9a-f]{64}$'
   OR p_inicio IS NULL OR p_fin IS NULL OR p_inicio>=p_fin
   OR p_fin<=clock_timestamp()
   OR (p_limite IS NOT NULL AND p_limite NOT BETWEEN 1 AND 2147483647) THEN
   RETURN -1;
 END IF;
 INSERT INTO iglesia.codigo_consulta_menor(
   integrante_id,hash_codigo,codigo_visible,inicio,fin,creador_id,alcance,limite)
 VALUES(NULL,p_hash,p_codigo,p_inicio,p_fin,actor.id,'general',p_limite)
 RETURNING id INTO new_id;
 INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,
   despues,origen,resultado,correlacion)
 VALUES(actor.id,actor.rol,'codigos','crear_codigo_consulta_menores',
   'codigo_consulta_menor',new_id::text,
   jsonb_build_object('alcance','general','inicio',p_inicio,'fin',p_fin,'limite',p_limite),
   'web','exito',gen_random_uuid());
 RETURN new_id;
END $$;

-- Vista administrativa: igual que los códigos de eventos y autorregistro,
-- Pastoral puede volver a visualizar el código mientras tenga acceso.
CREATE OR REPLACE FUNCTION acceso.listar_codigos_consulta_menor_visibles(
 p_sesion text,p_limite integer,p_offset integer)
RETURNS TABLE(id bigint,integrante_id bigint,nombre text,documento text,
  inicio timestamptz,fin timestamptz,limite integer,usos integer,
  revocado timestamptz,codigo text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF p_limite NOT BETWEEN 1 AND 50 OR p_offset NOT BETWEEN 0 AND 1000000 THEN
   RAISE EXCEPTION 'parametros_invalidos' USING ERRCODE='22023'; END IF;
 IF NOT EXISTS(SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol='pastoral')
 THEN RAISE EXCEPTION 'acceso_denegado' USING ERRCODE='42501'; END IF;
 RETURN QUERY
 SELECT c.id,c.integrante_id,
   CASE WHEN c.alcance='general' THEN 'Todos los menores autorizados'::text
        ELSE concat_ws(' ',p.nombres,p.apellidos) END,
   coalesce(p.documento,''),c.inicio,c.fin,c.limite,c.usos,c.revocado,
   c.codigo_visible
 FROM iglesia.codigo_consulta_menor c
 LEFT JOIN iglesia.persona p ON p.id=c.integrante_id
 ORDER BY c.id DESC LIMIT p_limite OFFSET p_offset;
END $$;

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
   AND c.revocado IS NULL AND (c.limite IS NULL OR c.usos<c.limite)
   AND c.usos<2147483647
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

REVOKE ALL ON FUNCTION
 acceso.crear_codigo_consulta_menor_general(text,text,text,timestamptz,timestamptz,integer),
 acceso.listar_codigos_consulta_menor_visibles(text,integer,integer)
 FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
 acceso.crear_codigo_consulta_menor_general(text,text,text,timestamptz,timestamptz,integer),
 acceso.listar_codigos_consulta_menor_visibles(text,integer,integer)
 TO abonos_app;
COMMIT;
