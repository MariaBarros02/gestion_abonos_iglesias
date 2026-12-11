BEGIN;
SELECT pg_advisory_xact_lock(87102);

CREATE TABLE IF NOT EXISTS iglesia.recaudo_objetivo (
  recaudo_id bigint PRIMARY KEY REFERENCES iglesia.recaudo(id),
  edad_min int CHECK (edad_min BETWEEN 0 AND 150),
  edad_max int CHECK (edad_max BETWEEN 0 AND 150),
  generos text[] NOT NULL DEFAULT '{}',
  seleccion_individual boolean NOT NULL DEFAULT false,
  CHECK (edad_min IS NULL OR edad_max IS NULL OR edad_min<=edad_max)
);
CREATE TABLE IF NOT EXISTS iglesia.recaudo_elegible (
  recaudo_id bigint NOT NULL REFERENCES iglesia.recaudo(id),
  integrante_id bigint NOT NULL REFERENCES iglesia.integrante(id),
  PRIMARY KEY (recaudo_id,integrante_id)
);

CREATE OR REPLACE FUNCTION acceso.detalle_recaudo_gestion(p_sesion text,p_id bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT to_jsonb(r) || jsonb_build_object(
    'objetivo',coalesce((SELECT to_jsonb(o) || jsonb_build_object('elegibles',
      (SELECT coalesce(jsonb_agg(x.integrante_id ORDER BY x.integrante_id),'[]'::jsonb)
       FROM iglesia.recaudo_elegible x WHERE x.recaudo_id=r.id))
       FROM iglesia.recaudo_objetivo o WHERE o.recaudo_id=r.id),'{}'::jsonb),
    'participantes', (SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,
       'integrante_id',p.integrante_id,'nombre',concat_ws(' ',i.nombres,i.apellidos),
       'compromiso',p.compromiso,'precio_adquirido',p.precio_adquirido,'estado',p.estado)
       ORDER BY p.id),'[]'::jsonb) FROM iglesia.participante p
       JOIN iglesia.persona i ON i.id=p.integrante_id WHERE p.recaudo_id=r.id),
    'etapas',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'nombre',e.nombre,
       'inicio',lower(v.periodo),'fin',upper(v.periodo),'precio',v.precio)
       ORDER BY lower(v.periodo)),'[]'::jsonb) FROM iglesia.etapa e
       JOIN iglesia.etapa_version v ON v.etapa_id=e.id AND v.version_vigencia @> clock_timestamp()
       WHERE e.recaudo_id=r.id))
  FROM iglesia.recaudo r WHERE r.id=p_id
    AND EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol='pastoral')
$$;

CREATE OR REPLACE FUNCTION acceso.guardar_objetivo_recaudo(p_sesion text,p_id bigint,p_datos jsonb)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; x jsonb;
BEGIN
  SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
  IF NOT FOUND THEN RETURN 'denegado'; END IF;
  PERFORM 1 FROM iglesia.recaudo WHERE id=p_id FOR UPDATE;
  IF NOT FOUND THEN RETURN 'inexistente'; END IF;
  IF EXISTS (SELECT 1 FROM iglesia.evento WHERE recaudo_id=p_id) THEN RETURN 'recaudo_asociado'; END IF;
  IF (p_datos->>'edad_min')::int > (p_datos->>'edad_max')::int OR
     EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(p_datos->'generos','[]'::jsonb)) g
       WHERE g NOT IN ('F','M','NR')) THEN RETURN 'objetivo_invalido'; END IF;
  IF (p_datos->>'seleccion_individual')::boolean AND
     jsonb_array_length(coalesce(p_datos->'elegibles','[]'::jsonb))=0 THEN RETURN 'objetivo_invalido'; END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(coalesce(p_datos->'elegibles','[]'::jsonb)) LOOP
    IF NOT EXISTS (SELECT 1 FROM iglesia.integrante WHERE id=(x #>> '{}')::bigint
                   AND estado='activo' AND NOT tratamiento_restringido)
    THEN RETURN 'integrante_no_elegible'; END IF;
  END LOOP;
  INSERT INTO iglesia.recaudo_objetivo(recaudo_id,edad_min,edad_max,generos,seleccion_individual)
  VALUES (p_id,(p_datos->>'edad_min')::int,(p_datos->>'edad_max')::int,
    ARRAY(SELECT jsonb_array_elements_text(coalesce(p_datos->'generos','[]'::jsonb))),
    coalesce((p_datos->>'seleccion_individual')::boolean,false))
  ON CONFLICT (recaudo_id) DO UPDATE SET edad_min=excluded.edad_min,edad_max=excluded.edad_max,
    generos=excluded.generos,seleccion_individual=excluded.seleccion_individual;
  DELETE FROM iglesia.recaudo_elegible WHERE recaudo_id=p_id;
  INSERT INTO iglesia.recaudo_elegible(recaudo_id,integrante_id)
    SELECT p_id, DISTINCT_IDS.id FROM (SELECT DISTINCT value::bigint AS id FROM
      jsonb_array_elements_text(coalesce(p_datos->'elegibles','[]'::jsonb))) DISTINCT_IDS;
  INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,despues,origen,resultado,correlacion)
  VALUES(actor.id,actor.rol,'recaudos','guardar_objetivo','recaudo',p_id::text,p_datos,'web','exito',gen_random_uuid());
  RETURN 'ok';
END $$;

CREATE OR REPLACE FUNCTION acceso.inscribir_recaudo(p_sesion text,p_id bigint,p_integrante bigint,p_precio numeric)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; r iglesia.recaudo%ROWTYPE; o iglesia.recaudo_objetivo%ROWTYPE; persona record; nuevo bigint;
BEGIN
  SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
  IF NOT FOUND THEN RETURN 'denegado'; END IF;
  SELECT * INTO r FROM iglesia.recaudo WHERE id=p_id FOR UPDATE;
  IF NOT FOUND THEN RETURN 'inexistente'; END IF;
  IF r.estado<>'activo' OR (r.fin IS NOT NULL AND r.fin<=clock_timestamp())
    THEN RETURN 'recaudo_no_disponible'; END IF;
  IF EXISTS (SELECT 1 FROM iglesia.evento WHERE recaudo_id=p_id) THEN RETURN 'recaudo_asociado'; END IF;
  SELECT i.estado,i.tratamiento_restringido,p.nacimiento,p.genero INTO persona
    FROM iglesia.integrante i JOIN iglesia.persona p ON p.id=i.id
    WHERE i.id=p_integrante FOR SHARE OF i,p;
  IF NOT FOUND OR persona.estado<>'activo' OR persona.tratamiento_restringido
    THEN RETURN 'integrante_no_elegible'; END IF;
  SELECT * INTO o FROM iglesia.recaudo_objetivo WHERE recaudo_id=p_id;
  IF FOUND AND ((o.edad_min IS NOT NULL AND extract(year FROM age(current_date,persona.nacimiento))<o.edad_min)
    OR (o.edad_max IS NOT NULL AND extract(year FROM age(current_date,persona.nacimiento))>o.edad_max)
    OR (cardinality(o.generos)>0 AND NOT persona.genero=ANY(o.generos))
    OR (o.seleccion_individual AND NOT EXISTS
       (SELECT 1 FROM iglesia.recaudo_elegible WHERE recaudo_id=p_id AND integrante_id=p_integrante)))
    THEN RETURN 'integrante_no_elegible'; END IF;
  IF EXISTS (SELECT 1 FROM iglesia.participante WHERE recaudo_id=p_id AND integrante_id=p_integrante AND estado='activo')
    THEN RETURN 'ya_inscrito'; END IF;
  IF (r.modalidad='variable' AND (p_precio IS NULL OR p_precio<=0)) OR
     (r.modalidad<>'variable' AND p_precio IS NOT NULL) THEN RETURN 'precio_invalido'; END IF;
  INSERT INTO iglesia.participante(recaudo_id,integrante_id,estado,compromiso)
  VALUES(p_id,p_integrante,'activo',CASE r.modalidad WHEN 'fijo' THEN r.precio
    WHEN 'variable' THEN p_precio ELSE NULL END) RETURNING id INTO nuevo;
  IF r.modalidad='variable' THEN
    INSERT INTO iglesia.precio_historial(participante_id,efectivo,precio,asegurado,causa,correlacion)
    VALUES(nuevo,clock_timestamp(),p_precio,false,'Precio individual inicial',gen_random_uuid());
  END IF;
  INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,despues,origen,resultado,correlacion)
  VALUES(actor.id,actor.rol,'recaudos','inscribir_participante','participante',nuevo::text,
    jsonb_build_object('recaudo_id',p_id,'integrante_id',p_integrante,'compromiso',p_precio),
    'web','exito',gen_random_uuid());
  RETURN 'ok';
END $$;

CREATE OR REPLACE FUNCTION acceso.precio_individual(p_sesion text,p_participante bigint,p_precio numeric,p_motivo text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; part iglesia.participante%ROWTYPE;
BEGIN
  SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
  IF NOT FOUND THEN RETURN 'denegado'; END IF;
  SELECT * INTO part FROM iglesia.participante WHERE id=p_participante FOR UPDATE;
  IF NOT FOUND THEN RETURN 'inexistente'; END IF;
  IF NOT EXISTS (SELECT 1 FROM iglesia.recaudo WHERE id=part.recaudo_id AND modalidad='variable')
    OR part.estado<>'activo' OR part.precio_adquirido IS NOT NULL THEN RETURN 'precio_bloqueado'; END IF;
  IF p_precio IS NULL OR p_precio<=0 OR nullif(btrim(p_motivo),'') IS NULL
    THEN RETURN 'precio_invalido'; END IF;
  UPDATE iglesia.participante SET compromiso=p_precio WHERE id=p_participante;
  INSERT INTO iglesia.precio_historial(participante_id,efectivo,precio,asegurado,causa,correlacion)
  VALUES(p_participante,clock_timestamp(),p_precio,false,p_motivo,gen_random_uuid());
  INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,antes,despues,motivo,origen,resultado,correlacion)
  VALUES(actor.id,actor.rol,'recaudos','precio_individual','participante',p_participante::text,
    jsonb_build_object('compromiso',part.compromiso),jsonb_build_object('compromiso',p_precio),
    p_motivo,'web','exito',gen_random_uuid());
  RETURN 'ok';
END $$;

CREATE OR REPLACE FUNCTION acceso.precio_inscrito_evento(p_sesion text,p_evento bigint,
  p_integrante bigint,p_precio numeric,p_motivo text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE participant_id bigint;
BEGIN
  SELECT p.id INTO participant_id FROM iglesia.participante p
    JOIN iglesia.inscripcion i ON i.id=p.inscripcion_id
    WHERE i.evento_id=p_evento AND p.integrante_id=p_integrante AND p.estado='activo';
  IF NOT FOUND THEN RETURN 'inexistente'; END IF;
  RETURN acceso.precio_individual(p_sesion,participant_id,p_precio,p_motivo);
END $$;

CREATE OR REPLACE FUNCTION acceso.precio_individual_recaudo(p_sesion text,p_recaudo bigint,
  p_participante bigint,p_precio numeric,p_motivo text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM iglesia.participante
    WHERE id=p_participante AND recaudo_id=p_recaudo) THEN RETURN 'inexistente'; END IF;
  RETURN acceso.precio_individual(p_sesion,p_participante,p_precio,p_motivo);
END $$;

CREATE OR REPLACE FUNCTION acceso.modalidad_evento(p_sesion text,p_evento bigint)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT r.modalidad FROM iglesia.evento e JOIN iglesia.recaudo r ON r.id=e.recaudo_id
  WHERE e.id=p_evento AND EXISTS
    (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol='pastoral')
$$;

CREATE OR REPLACE FUNCTION acceso.recaudo_evento_gestion(p_sesion text,p_evento bigint)
RETURNS bigint LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT e.recaudo_id FROM iglesia.evento e WHERE e.id=p_evento AND EXISTS
    (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol='pastoral')
$$;

CREATE OR REPLACE FUNCTION acceso.guardar_etapa_recaudo(p_sesion text,p_recaudo bigint,p_etapa bigint,
  p_nombre text,p_inicio timestamptz,p_fin timestamptz,p_precio numeric,p_motivo text)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; old iglesia.etapa_version%ROWTYPE; old_name text; instante timestamptz:=clock_timestamp(); result_id bigint;
BEGIN
  SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
  IF NOT FOUND THEN RETURN -1; END IF;
  PERFORM 1 FROM iglesia.recaudo WHERE id=p_recaudo AND modalidad='escalonado' FOR UPDATE;
  IF NOT FOUND THEN RETURN -2; END IF;
  IF nullif(btrim(p_nombre),'') IS NULL OR length(p_nombre)>160 OR p_precio IS NULL OR p_precio<=0
    OR p_inicio IS NULL OR p_fin IS NULL OR p_fin<=p_inicio THEN RETURN -3; END IF;
  IF p_etapa IS NOT NULL THEN
    SELECT v.* INTO old FROM iglesia.etapa e JOIN iglesia.etapa_version v
      ON v.etapa_id=e.id WHERE e.id=p_etapa AND e.recaudo_id=p_recaudo
      AND v.version_vigencia @> instante FOR UPDATE OF e,v;
    IF NOT FOUND OR upper(old.periodo)<=instante THEN RETURN -2; END IF;
    SELECT nombre INTO old_name FROM iglesia.etapa WHERE id=p_etapa;
    IF lower(old.periodo)<=instante AND (lower(old.periodo)<>p_inicio OR upper(old.periodo)<>p_fin OR old_name<>p_nombre)
      THEN RETURN -4; END IF;
    IF nullif(btrim(p_motivo),'') IS NULL THEN RETURN -5; END IF;
  END IF;
  IF EXISTS (SELECT 1 FROM iglesia.etapa_version v WHERE v.recaudo_id=p_recaudo
      AND (p_etapa IS NULL OR v.etapa_id<>p_etapa) AND v.version_vigencia @> instante
      AND v.periodo && tstzrange(p_inicio,p_fin,'[)')) THEN RETURN -6; END IF;
  IF p_etapa IS NULL THEN
    INSERT INTO iglesia.etapa(recaudo_id,nombre) VALUES(p_recaudo,btrim(p_nombre)) RETURNING id INTO result_id;
  ELSE
    result_id:=p_etapa;
    UPDATE iglesia.etapa SET nombre=btrim(p_nombre) WHERE id=result_id;
    UPDATE iglesia.etapa_version SET version_vigencia=tstzrange(lower(version_vigencia),instante,'[)') WHERE id=old.id;
  END IF;
  INSERT INTO iglesia.etapa_version(etapa_id,recaudo_id,periodo,version_vigencia,precio,motivo,autor_id)
  VALUES(result_id,p_recaudo,tstzrange(p_inicio,p_fin,'[)'),tstzrange(instante,NULL,'[)'),
    p_precio,p_motivo,actor.id);
  INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,antes,despues,motivo,origen,resultado,correlacion)
  VALUES(actor.id,actor.rol,'recaudos','guardar_etapa','etapa',result_id::text,
    CASE WHEN p_etapa IS NULL THEN NULL ELSE jsonb_build_object('precio',old.precio,'inicio',lower(old.periodo),'fin',upper(old.periodo)) END,
    jsonb_build_object('precio',p_precio,'inicio',p_inicio,'fin',p_fin),p_motivo,'web','exito',gen_random_uuid());
  RETURN result_id;
END $$;

-- RF-035: only valid net payments can freeze a tier; partial payments never do.
CREATE OR REPLACE FUNCTION iglesia.asegurar_precio_escalonado()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE part iglesia.participante%ROWTYPE; vigente numeric; neto numeric;
BEGIN
  IF NEW.participante_id IS NULL THEN RETURN NEW; END IF;
  SELECT * INTO part FROM iglesia.participante WHERE id=NEW.participante_id FOR UPDATE;
  IF NOT FOUND OR part.estado<>'activo' OR NOT EXISTS
    (SELECT 1 FROM iglesia.recaudo WHERE id=part.recaudo_id AND modalidad='escalonado')
    THEN RETURN NEW; END IF;
  SELECT v.precio INTO vigente FROM iglesia.etapa_version v
    WHERE v.recaudo_id=part.recaudo_id AND v.periodo @> NEW.recepcion_original
      AND v.version_vigencia @> NEW.registrado ORDER BY v.id DESC LIMIT 1;
  SELECT coalesce(sum(CASE WHEN tipo IN ('abono','traslado_entrada') THEN monto ELSE -monto END),0)
    INTO neto FROM iglesia.movimiento WHERE participante_id=part.id;
  IF part.precio_adquirido IS NOT NULL AND neto<part.precio_adquirido THEN
    UPDATE iglesia.participante SET precio_adquirido=NULL,adquirido_en=NULL,compromiso=NULL WHERE id=part.id;
    INSERT INTO iglesia.precio_historial(participante_id,efectivo,precio,asegurado,causa,correlacion)
    VALUES(part.id,NEW.recepcion_original,part.precio_adquirido,false,'Devolución o ajuste del saldo',NEW.correlacion);
  ELSIF part.precio_adquirido IS NULL AND vigente IS NOT NULL AND neto>=vigente THEN
    UPDATE iglesia.participante SET precio_adquirido=vigente,adquirido_en=NEW.recepcion_original,compromiso=vigente WHERE id=part.id;
    INSERT INTO iglesia.precio_historial(participante_id,efectivo,precio,asegurado,causa,correlacion)
    VALUES(part.id,NEW.recepcion_original,vigente,true,'Precio escalonado cubierto',NEW.correlacion);
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS asegurar_precio_escalonado ON iglesia.movimiento;
CREATE TRIGGER asegurar_precio_escalonado AFTER INSERT ON iglesia.movimiento
  FOR EACH ROW EXECUTE FUNCTION iglesia.asegurar_precio_escalonado();

REVOKE ALL ON FUNCTION acceso.guardar_objetivo_recaudo(text,bigint,jsonb),
  acceso.inscribir_recaudo(text,bigint,bigint,numeric),acceso.precio_individual(text,bigint,numeric,text),
  acceso.precio_inscrito_evento(text,bigint,bigint,numeric,text),
  acceso.precio_individual_recaudo(text,bigint,bigint,numeric,text),
  acceso.modalidad_evento(text,bigint),
  acceso.recaudo_evento_gestion(text,bigint),
  acceso.guardar_etapa_recaudo(text,bigint,bigint,text,timestamptz,timestamptz,numeric,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.guardar_objetivo_recaudo(text,bigint,jsonb),
  acceso.inscribir_recaudo(text,bigint,bigint,numeric),acceso.precio_individual(text,bigint,numeric,text),
  acceso.precio_inscrito_evento(text,bigint,bigint,numeric,text),
  acceso.precio_individual_recaudo(text,bigint,bigint,numeric,text),
  acceso.modalidad_evento(text,bigint),
  acceso.recaudo_evento_gestion(text,bigint),
  acceso.guardar_etapa_recaudo(text,bigint,bigint,text,timestamptz,timestamptz,numeric,text) TO abonos_app;
COMMIT;
