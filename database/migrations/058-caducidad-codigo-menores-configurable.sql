BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- La caducidad del código general es la fecha elegida por Pastoral.
-- Se mantiene la prohibición de fechas pasadas o periodos invertidos.
CREATE OR REPLACE FUNCTION acceso.crear_codigo_consulta_menor_general(
 p_sesion text,p_hash text,p_inicio timestamptz,p_fin timestamptz,p_limite integer)
RETURNS bigint LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; new_id bigint;
BEGIN
 SELECT * INTO actor FROM acceso.actor_operativo(p_sesion, ARRAY['pastoral']);
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF p_hash IS NULL OR p_hash !~ '^[0-9a-f]{64}$'
   OR p_inicio IS NULL OR p_fin IS NULL OR p_inicio>=p_fin
   OR p_fin<=clock_timestamp()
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
COMMIT;
