BEGIN;
SELECT pg_advisory_xact_lock(87102);

CREATE OR REPLACE VIEW portal.eventos AS
SELECT e.id,e.nombre,e.descripcion,e.inicio,e.fin,e.recaudo_id IS NOT NULL AS es_de_pago,
  CASE WHEN r.estado='activo' THEN
    CASE r.modalidad WHEN 'fijo' THEN r.precio WHEN 'escalonado' THEN
      (SELECT v.precio FROM iglesia.etapa_version v WHERE v.recaudo_id=r.id
       AND v.periodo @> statement_timestamp() AND v.version_vigencia @> statement_timestamp()) END
  END AS precio_publico,
  e.autoinscripcion AND e.inscripcion_inicio<=statement_timestamp()
    AND e.inscripcion_fin>statement_timestamp() AS inscripcion_abierta,
  e.imagen IS NOT NULL AS tiene_imagen
FROM iglesia.evento e LEFT JOIN iglesia.recaudo r ON r.id=e.recaudo_id
WHERE e.publico AND e.publicado AND e.estado='activo' AND e.fin>statement_timestamp();

CREATE OR REPLACE FUNCTION portal.imagen_evento(p_id bigint)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT e.imagen FROM iglesia.evento e WHERE e.id=p_id AND e.imagen IS NOT NULL
    AND e.publico AND e.publicado AND e.estado='activo' AND e.fin>statement_timestamp()
$$;
REVOKE ALL ON FUNCTION portal.imagen_evento(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal.imagen_evento(bigint) TO abonos_app;

-- All event writes run with the actor's session checked inside the database.
CREATE OR REPLACE FUNCTION acceso.crear_recaudo_evento(p_sesion text, p_datos jsonb)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE actor record; nuevo bigint;
BEGIN
    SELECT * INTO actor FROM acceso.actor_operativo(p_sesion, ARRAY['pastoral']);
    IF NOT FOUND THEN RETURN NULL; END IF;
    IF NOT EXISTS (SELECT 1 FROM iglesia.categoria WHERE id = (p_datos->>'categoria_id')::bigint AND activo)
       OR (p_datos->>'responsable_id' IS NOT NULL AND NOT EXISTS
           (SELECT 1 FROM iglesia.integrante WHERE id = (p_datos->>'responsable_id')::bigint AND estado = 'activo'))
    THEN RETURN -1; END IF;
    INSERT INTO iglesia.recaudo(nombre, descripcion, imagen, categoria_id, responsable_id,
        modalidad, precio, meta, inicio, fin, estado, publico, publicado, permanente)
    VALUES (p_datos->>'nombre', p_datos->>'descripcion', p_datos->>'imagen',
        (p_datos->>'categoria_id')::bigint, (p_datos->>'responsable_id')::bigint,
        p_datos->>'modalidad', (p_datos->>'precio')::numeric, (p_datos->>'meta')::numeric,
        (p_datos->>'inicio')::timestamptz, (p_datos->>'fin')::timestamptz,
        p_datos->>'estado', (p_datos->>'publico')::boolean,
        (p_datos->>'publicado')::boolean, (p_datos->>'permanente')::boolean)
    RETURNING id INTO nuevo;
    INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,despues,origen,resultado,correlacion)
    VALUES (actor.id,actor.rol,'recaudos','crear_recaudo','recaudo',nuevo::text,
        jsonb_build_object('nombre',p_datos->>'nombre','modalidad',p_datos->>'modalidad'),
        'web','exito',gen_random_uuid());
    RETURN nuevo;
END $$;

CREATE OR REPLACE FUNCTION acceso.recaudos_para_evento(p_sesion text)
RETURNS TABLE(id bigint,nombre text,modalidad text,precio numeric,estado text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT r.id,r.nombre,r.modalidad,r.precio,r.estado FROM iglesia.recaudo r
    WHERE r.estado = 'activo'
      AND NOT EXISTS (SELECT 1 FROM iglesia.evento e WHERE e.recaudo_id = r.id)
      AND EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol = 'pastoral')
    ORDER BY r.id DESC
$$;

CREATE OR REPLACE FUNCTION acceso.listar_eventos(p_sesion text,p_limite int,p_offset int)
RETURNS TABLE(id bigint,nombre text,descripcion text,imagen text,inicio timestamptz,fin timestamptz,
    inscripcion_inicio timestamptz,inscripcion_fin timestamptz,estado text,publico boolean,
    publicado boolean,autoinscripcion boolean,capacidad int,edad_min int,edad_max int,
    generos text[],seleccion_individual boolean,recaudo_id bigint,recaudo text,
    inscritos bigint,asegurados bigint,temporales bigint,disponibles int)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT e.id,e.nombre,e.descripcion,e.imagen,e.inicio,e.fin,e.inscripcion_inicio,e.inscripcion_fin,
        e.estado,e.publico,e.publicado,e.autoinscripcion,e.capacidad,e.edad_min,e.edad_max,
        e.generos,e.seleccion_individual,e.recaudo_id,r.nombre,
        count(i.id) FILTER (WHERE i.estado = 'activa'),
        count(i.id) FILTER (WHERE i.estado = 'activa' AND i.cupo = 'asegurado'),
        count(i.id) FILTER (WHERE i.estado = 'activa' AND i.cupo = 'temporal' AND i.vence > statement_timestamp()),
        CASE WHEN e.capacidad IS NULL THEN NULL ELSE greatest(0,e.capacidad -
          (count(i.id) FILTER (WHERE i.estado = 'activa' AND (i.cupo = 'asegurado' OR
           (i.cupo = 'temporal' AND i.vence > statement_timestamp()))))::int) END
    FROM iglesia.evento e LEFT JOIN iglesia.recaudo r ON r.id = e.recaudo_id
    LEFT JOIN iglesia.inscripcion i ON i.evento_id = e.id
    WHERE EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol = 'pastoral')
    GROUP BY e.id,r.nombre ORDER BY e.id DESC LIMIT p_limite OFFSET p_offset
$$;

CREATE OR REPLACE FUNCTION acceso.detalle_evento(p_sesion text,p_evento bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
      'politica', (SELECT to_jsonb(p) FROM iglesia.politica_reserva p WHERE p.evento_id=e.id
                   ORDER BY p.vigente_desde DESC,p.id DESC LIMIT 1),
      'elegibles', (SELECT coalesce(jsonb_agg(x.integrante_id),'[]'::jsonb)
                    FROM iglesia.evento_elegible x WHERE x.evento_id=e.id),
      'inscripciones', (SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.id,'integrante_id',i.integrante_id,
            'nombre',concat_ws(' ',pe.nombres,pe.apellidos),'documento',pe.documento,
            'estado',i.estado,'cupo',CASE WHEN i.cupo='temporal' AND i.vence<=statement_timestamp()
              THEN 'liberado' ELSE i.cupo END,'vence',i.vence,
            'abonado',coalesce((SELECT sum(CASE WHEN m.tipo IN ('abono','traslado_entrada') THEN m.monto ELSE -m.monto END)
              FROM iglesia.participante pa JOIN iglesia.movimiento m ON m.participante_id=pa.id
              WHERE pa.inscripcion_id=i.id),0),
            'compromiso',pa.compromiso) ORDER BY i.id DESC),'[]'::jsonb)
            FROM iglesia.inscripcion i JOIN iglesia.persona pe ON pe.id=i.integrante_id
            LEFT JOIN iglesia.participante pa ON pa.inscripcion_id=i.id WHERE i.evento_id=e.id))
    FROM iglesia.evento e WHERE e.id=p_evento
      AND EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol='pastoral')
$$;

CREATE OR REPLACE FUNCTION acceso.guardar_evento(p_sesion text,p_id bigint,p_datos jsonb)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE actor record; anterior iglesia.evento%ROWTYPE; nuevo bigint; vinculacion bigint;
  ocupados int; ahora timestamptz := clock_timestamp();
BEGIN
    SELECT * INTO actor FROM acceso.actor_operativo(p_sesion, ARRAY['pastoral']);
    IF NOT FOUND THEN RETURN NULL; END IF;
    IF p_id IS NOT NULL THEN
      SELECT * INTO anterior FROM iglesia.evento WHERE id=p_id FOR UPDATE;
      IF NOT FOUND THEN RETURN -1; END IF;
      IF anterior.estado IN ('cancelado','archivado') OR
        ((p_datos->>'publicado')::boolean AND (anterior.estado<>'activo' OR NOT (p_datos->>'publico')::boolean))
      THEN RETURN -2; END IF;
    END IF;
    IF p_id IS NULL AND ((p_datos->>'fin')::timestamptz<=ahora OR
       ((p_datos->>'publicado')::boolean AND NOT (p_datos->>'publico')::boolean))
    THEN RETURN -2; END IF;
    vinculacion := (p_datos->>'recaudo_id')::bigint;
    IF vinculacion IS NULL AND p_id IS NOT NULL AND
      (SELECT p.modalidad FROM iglesia.politica_reserva p WHERE p.evento_id=p_id
        ORDER BY p.vigente_desde DESC,p.id DESC LIMIT 1)<>'inmediata'
    THEN RETURN -4; END IF;
    IF vinculacion IS NOT NULL AND NOT EXISTS
      (SELECT 1 FROM iglesia.recaudo r WHERE r.id=vinculacion AND r.estado='activo'
        AND (p_id IS NULL OR NOT EXISTS
          (SELECT 1 FROM iglesia.evento x WHERE x.recaudo_id=r.id AND x.id<>p_id)))
    THEN RETURN -3; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements_text(p_datos->'elegibles') x
      WHERE NOT EXISTS (SELECT 1 FROM iglesia.integrante i WHERE i.id=x.value::bigint
        AND i.estado='activo' AND NOT i.tratamiento_restringido))
    THEN RETURN -6; END IF;
    IF p_id IS NOT NULL AND anterior.recaudo_id IS DISTINCT FROM vinculacion
      AND EXISTS (SELECT 1 FROM iglesia.inscripcion WHERE evento_id=p_id)
    THEN RETURN -4; END IF;
    IF p_id IS NOT NULL THEN
      SELECT count(*) INTO ocupados FROM iglesia.inscripcion i WHERE i.evento_id=p_id
        AND i.estado='activa' AND (i.cupo='asegurado' OR (i.cupo='temporal' AND i.vence>ahora));
      IF (p_datos->>'capacidad')::int IS NOT NULL AND (p_datos->>'capacidad')::int < ocupados THEN RETURN -5; END IF;
      UPDATE iglesia.evento SET nombre=p_datos->>'nombre',descripcion=p_datos->>'descripcion',
        imagen=coalesce(p_datos->>'imagen',imagen),inicio=(p_datos->>'inicio')::timestamptz,
        fin=(p_datos->>'fin')::timestamptz,inscripcion_inicio=(p_datos->>'inscripcion_inicio')::timestamptz,
        inscripcion_fin=(p_datos->>'inscripcion_fin')::timestamptz,recaudo_id=vinculacion,
        publico=(p_datos->>'publico')::boolean,publicado=(p_datos->>'publicado')::boolean,
        autoinscripcion=(p_datos->>'autoinscripcion')::boolean,capacidad=(p_datos->>'capacidad')::int,
        edad_min=(p_datos->>'edad_min')::int,edad_max=(p_datos->>'edad_max')::int,
        generos=ARRAY(SELECT jsonb_array_elements_text(p_datos->'generos')),
        seleccion_individual=(p_datos->>'seleccion_individual')::boolean WHERE id=p_id;
      nuevo := p_id;
      DELETE FROM iglesia.evento_elegible WHERE evento_id=p_id;
    ELSE
      INSERT INTO iglesia.evento(nombre,descripcion,imagen,inicio,fin,inscripcion_inicio,inscripcion_fin,
        estado,publico,publicado,autoinscripcion,capacidad,edad_min,edad_max,generos,seleccion_individual,recaudo_id)
      VALUES (p_datos->>'nombre',p_datos->>'descripcion',p_datos->>'imagen',
        (p_datos->>'inicio')::timestamptz,(p_datos->>'fin')::timestamptz,
        (p_datos->>'inscripcion_inicio')::timestamptz,(p_datos->>'inscripcion_fin')::timestamptz,
        'activo',(p_datos->>'publico')::boolean,(p_datos->>'publicado')::boolean,(p_datos->>'autoinscripcion')::boolean,
        (p_datos->>'capacidad')::int,(p_datos->>'edad_min')::int,(p_datos->>'edad_max')::int,
        ARRAY(SELECT jsonb_array_elements_text(p_datos->'generos')),
        (p_datos->>'seleccion_individual')::boolean,vinculacion) RETURNING id INTO nuevo;
      INSERT INTO iglesia.politica_reserva(evento_id,modalidad) VALUES (nuevo,'inmediata');
    END IF;
    INSERT INTO iglesia.evento_elegible(evento_id,integrante_id)
    SELECT nuevo,(x.value)::bigint FROM jsonb_array_elements_text(p_datos->'elegibles') x
    JOIN iglesia.integrante i ON i.id=(x.value)::bigint WHERE i.estado='activo'
    ON CONFLICT DO NOTHING;
    INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,antes,despues,origen,resultado,correlacion)
    VALUES(actor.id,actor.rol,'eventos',CASE WHEN p_id IS NULL THEN 'crear_evento' ELSE 'editar_evento' END,
      'evento',nuevo::text,CASE WHEN p_id IS NULL THEN NULL ELSE
        jsonb_build_object('nombre',anterior.nombre,'recaudo_id',anterior.recaudo_id,
          'capacidad',anterior.capacidad,'publico',anterior.publico,'publicado',anterior.publicado) END,
      jsonb_build_object('nombre',p_datos->>'nombre','recaudo_id',vinculacion),
      'web','exito',gen_random_uuid());
    RETURN nuevo;
END $$;

CREATE OR REPLACE FUNCTION acceso.estado_evento(p_sesion text,p_id bigint,p_estado text,p_motivo text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE actor record; anterior iglesia.evento%ROWTYPE;
BEGIN
    SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
    IF NOT FOUND THEN RETURN 'denegado'; END IF;
    SELECT * INTO anterior FROM iglesia.evento WHERE id=p_id FOR UPDATE;
    IF NOT FOUND THEN RETURN 'inexistente'; END IF;
    IF NOT ((anterior.estado='borrador' AND p_estado IN ('activo','cancelado'))
      OR (anterior.estado='activo' AND p_estado IN ('finalizado','cancelado'))
      OR (anterior.estado IN ('finalizado','cancelado') AND p_estado='archivado'))
    THEN RETURN 'transicion_invalida'; END IF;
    IF p_estado='activo' AND (anterior.fin<=clock_timestamp() OR
      (anterior.recaudo_id IS NOT NULL AND NOT EXISTS
        (SELECT 1 FROM iglesia.recaudo WHERE id=anterior.recaudo_id AND estado='activo')))
    THEN RETURN 'recaudo_o_fecha_invalida'; END IF;
    UPDATE iglesia.evento SET estado=p_estado,publicado=CASE WHEN p_estado='activo' THEN publicado ELSE false END
      WHERE id=p_id;
    IF p_estado='cancelado' THEN
      UPDATE iglesia.codigo SET revocado=clock_timestamp() WHERE evento_id=p_id AND revocado IS NULL;
      UPDATE iglesia.inscripcion SET estado='cancelada',cupo='liberado',motivo=p_motivo
        WHERE evento_id=p_id AND estado='activa';
      UPDATE iglesia.participante SET estado='cancelado' WHERE inscripcion_id IN
        (SELECT id FROM iglesia.inscripcion WHERE evento_id=p_id) AND estado='activo';
    END IF;
    INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,antes,despues,motivo,origen,resultado,correlacion)
    VALUES(actor.id,actor.rol,'eventos','cambiar_estado','evento',p_id::text,
      jsonb_build_object('estado',anterior.estado),jsonb_build_object('estado',p_estado),
      p_motivo,'web','exito',gen_random_uuid());
    RETURN 'ok';
END $$;

CREATE OR REPLACE FUNCTION acceso.politica_evento(p_sesion text,p_id bigint,p_modo text,p_minimo numeric,p_horas int,p_motivo text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; evento iglesia.evento%ROWTYPE; anterior iglesia.politica_reserva%ROWTYPE;
BEGIN
    SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
    IF NOT FOUND THEN RETURN 'denegado'; END IF;
    SELECT * INTO evento FROM iglesia.evento WHERE id=p_id FOR UPDATE;
    IF NOT FOUND THEN RETURN 'inexistente'; END IF;
    IF evento.estado NOT IN ('borrador','activo') OR (evento.recaudo_id IS NULL AND p_modo<>'inmediata')
      OR p_modo NOT IN ('inmediata','minimo','temporal')
      OR (p_modo='inmediata' AND (p_minimo IS NOT NULL OR p_horas IS NOT NULL))
      OR (p_modo<>'inmediata' AND (p_minimo IS NULL OR p_minimo<=0))
      OR (p_modo='temporal' AND (p_horas IS NULL OR p_horas<=0))
      OR (p_modo<>'temporal' AND p_horas IS NOT NULL)
    THEN RETURN 'politica_invalida'; END IF;
    SELECT * INTO anterior FROM iglesia.politica_reserva WHERE evento_id=p_id ORDER BY vigente_desde DESC,id DESC LIMIT 1;
    IF anterior.modalidad=p_modo AND anterior.minimo IS NOT DISTINCT FROM p_minimo
      AND anterior.horas IS NOT DISTINCT FROM p_horas THEN RETURN 'ok'; END IF;
    IF anterior.id IS NOT NULL AND (p_motivo IS NULL OR btrim(p_motivo)='') THEN RETURN 'motivo_requerido'; END IF;
    INSERT INTO iglesia.politica_reserva(evento_id,vigente_desde,modalidad,minimo,horas,motivo)
    VALUES(p_id,clock_timestamp(),p_modo,p_minimo,p_horas,p_motivo);
    INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,antes,despues,motivo,origen,resultado,correlacion)
    VALUES(actor.id,actor.rol,'eventos','cambiar_politica','evento',p_id::text,to_jsonb(anterior),
      jsonb_build_object('modalidad',p_modo,'minimo',p_minimo,'horas',p_horas),p_motivo,'web','exito',gen_random_uuid());
    RETURN 'ok';
END $$;

CREATE OR REPLACE FUNCTION acceso.inscribir_evento(p_sesion text,p_evento bigint,p_integrante bigint,p_motivo text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; e iglesia.evento%ROWTYPE; pol iglesia.politica_reserva%ROWTYPE;
  persona record; ocupado int; cupo text; vencimiento timestamptz; ins bigint;
BEGIN
    SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
    IF NOT FOUND THEN RETURN 'denegado'; END IF;
    SELECT * INTO e FROM iglesia.evento WHERE id=p_evento FOR UPDATE;
    IF NOT FOUND THEN RETURN 'inexistente'; END IF;
    IF e.estado<>'activo' OR e.fin<=clock_timestamp() OR
      (e.recaudo_id IS NOT NULL AND NOT EXISTS
        (SELECT 1 FROM iglesia.recaudo WHERE id=e.recaudo_id AND estado='activo'))
    THEN RETURN 'evento_no_disponible'; END IF;
    IF (clock_timestamp()<e.inscripcion_inicio OR clock_timestamp()>=e.inscripcion_fin)
      AND nullif(btrim(p_motivo),'') IS NULL THEN RETURN 'motivo_requerido'; END IF;
    SELECT i.estado,i.tratamiento_restringido,p.nacimiento,p.genero INTO persona
      FROM iglesia.integrante i JOIN iglesia.persona p ON p.id=i.id
      WHERE i.id=p_integrante FOR SHARE OF i,p;
    IF NOT FOUND OR persona.estado<>'activo' OR persona.tratamiento_restringido
      OR (e.edad_min IS NOT NULL AND extract(year FROM age((clock_timestamp() AT TIME ZONE
        coalesce((SELECT zona_horaria FROM iglesia.instancia WHERE id=1),'America/Bogota'))::date,persona.nacimiento))<e.edad_min)
      OR (e.edad_max IS NOT NULL AND extract(year FROM age((clock_timestamp() AT TIME ZONE
        coalesce((SELECT zona_horaria FROM iglesia.instancia WHERE id=1),'America/Bogota'))::date,persona.nacimiento))>e.edad_max)
      OR (coalesce(array_length(e.generos,1),0)>0 AND NOT persona.genero=ANY(e.generos))
      OR (e.seleccion_individual AND NOT EXISTS
         (SELECT 1 FROM iglesia.evento_elegible WHERE evento_id=p_evento AND integrante_id=p_integrante))
    THEN RETURN 'integrante_no_elegible'; END IF;
    IF EXISTS (SELECT 1 FROM iglesia.inscripcion WHERE evento_id=p_evento AND integrante_id=p_integrante AND estado='activa')
    THEN RETURN 'ya_inscrito'; END IF;
    SELECT * INTO pol FROM iglesia.politica_reserva WHERE evento_id=p_evento
      ORDER BY vigente_desde DESC,id DESC LIMIT 1;
    IF NOT FOUND THEN RETURN 'politica_invalida'; END IF;
    SELECT count(*) INTO ocupado FROM iglesia.inscripcion i WHERE i.evento_id=p_evento AND i.estado='activa'
      AND (i.cupo='asegurado' OR (i.cupo='temporal' AND i.vence>clock_timestamp()));
    IF e.capacidad IS NOT NULL AND ocupado>=e.capacidad AND pol.modalidad<>'minimo'
    THEN RETURN 'sin_cupos'; END IF;
    cupo := CASE pol.modalidad WHEN 'inmediata' THEN 'asegurado'
      WHEN 'temporal' THEN 'temporal' ELSE 'sin_asegurar' END;
    vencimiento := CASE WHEN pol.modalidad='temporal' THEN clock_timestamp()+make_interval(hours=>pol.horas) END;
    INSERT INTO iglesia.inscripcion(evento_id,integrante_id,politica_id,estado,cupo,vence,confirmada,motivo)
    VALUES(p_evento,p_integrante,pol.id,'activa',cupo,vencimiento,
      CASE WHEN cupo='asegurado' THEN clock_timestamp() END,p_motivo) RETURNING id INTO ins;
    IF e.recaudo_id IS NOT NULL THEN
      INSERT INTO iglesia.participante(recaudo_id,integrante_id,inscripcion_id,estado,compromiso)
      SELECT e.recaudo_id,p_integrante,ins,'activo',r.precio FROM iglesia.recaudo r WHERE r.id=e.recaudo_id;
    END IF;
    INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,despues,motivo,origen,resultado,correlacion)
    VALUES(actor.id,actor.rol,'eventos','inscribir_manual','inscripcion',ins::text,
      jsonb_build_object('evento_id',p_evento,'integrante_id',p_integrante,'cupo',cupo),
      p_motivo,'web','exito',gen_random_uuid());
    RETURN 'ok';
END $$;

CREATE OR REPLACE FUNCTION acceso.gestionar_inscripcion(p_sesion text,p_id bigint,p_accion text,p_motivo text,p_horas int)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; fila iglesia.inscripcion%ROWTYPE; evento iglesia.evento%ROWTYPE;
BEGIN
    SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
    IF NOT FOUND THEN RETURN 'denegado'; END IF;
    SELECT e.* INTO evento FROM iglesia.evento e JOIN iglesia.inscripcion i ON i.evento_id=e.id
      WHERE i.id=p_id FOR UPDATE OF e;
    IF NOT FOUND THEN RETURN 'inexistente'; END IF;
    SELECT * INTO fila FROM iglesia.inscripcion WHERE id=p_id FOR UPDATE;
    IF nullif(btrim(p_motivo),'') IS NULL THEN RETURN 'motivo_requerido'; END IF;
    IF p_accion='cancelar' AND fila.estado='activa' THEN
      UPDATE iglesia.inscripcion SET estado='cancelada',cupo='liberado',motivo=p_motivo WHERE id=p_id;
      UPDATE iglesia.participante SET estado='cancelado' WHERE inscripcion_id=p_id AND estado='activo';
    ELSIF p_accion='ampliar' AND fila.estado='activa' AND fila.cupo='temporal'
      AND fila.vence>clock_timestamp() AND p_horas BETWEEN 1 AND 8760 THEN
      UPDATE iglesia.inscripcion SET vence=vence+make_interval(hours=>p_horas),motivo=p_motivo WHERE id=p_id;
    ELSE RETURN 'accion_invalida'; END IF;
    INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,antes,despues,motivo,origen,resultado,correlacion)
    VALUES(actor.id,actor.rol,'eventos',p_accion,'inscripcion',p_id::text,to_jsonb(fila),
      jsonb_build_object('accion',p_accion,'horas',p_horas),p_motivo,'web','exito',gen_random_uuid());
    RETURN 'ok';
END $$;

CREATE OR REPLACE FUNCTION acceso.evento_autonomo(p_id bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT jsonb_build_object('id',e.id,'nombre',e.nombre,'descripcion',e.descripcion,
      'tiene_imagen',e.imagen IS NOT NULL,
      'inicio',e.inicio,'fin',e.fin,'inscripcion_inicio',e.inscripcion_inicio,
      'inscripcion_fin',e.inscripcion_fin,'recaudo',r.nombre,'precio',r.precio,
      'reserva',(SELECT jsonb_build_object('modalidad',p.modalidad,'minimo',p.minimo,'horas',p.horas)
        FROM iglesia.politica_reserva p WHERE p.evento_id=e.id
        ORDER BY p.vigente_desde DESC,p.id DESC LIMIT 1),
      'tipos_documento',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',d.id,'nombre',d.nombre)
        ORDER BY d.nombre),'[]'::jsonb) FROM iglesia.tipo_documento d WHERE d.activo))
    FROM iglesia.evento e LEFT JOIN iglesia.recaudo r ON r.id=e.recaudo_id
    WHERE e.id=p_id AND e.estado='activo' AND e.publico AND e.publicado AND e.autoinscripcion
      AND e.fin>statement_timestamp()
$$;

CREATE OR REPLACE FUNCTION acceso.autoinscribir_evento(p_evento bigint,p_hash text,p_tipo bigint,p_documento text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE e iglesia.evento%ROWTYPE; c iglesia.codigo%ROWTYPE; persona record;
  pol iglesia.politica_reserva%ROWTYPE; ocupados int; cupo text; ins bigint;
BEGIN
    SELECT * INTO e FROM iglesia.evento WHERE id=p_evento FOR UPDATE;
    IF NOT FOUND OR e.estado<>'activo' OR NOT e.publico OR NOT e.publicado OR NOT e.autoinscripcion
      OR clock_timestamp()<e.inscripcion_inicio OR clock_timestamp()>=e.inscripcion_fin
      OR clock_timestamp()>=e.fin OR (e.recaudo_id IS NOT NULL AND NOT EXISTS
        (SELECT 1 FROM iglesia.recaudo WHERE id=e.recaudo_id AND estado='activo'))
    THEN RETURN 'evento_no_disponible'; END IF;
    SELECT * INTO c FROM iglesia.codigo WHERE evento_id=p_evento AND hash_codigo=p_hash FOR UPDATE;
    IF NOT FOUND OR c.revocado IS NOT NULL OR c.inicio>clock_timestamp()
      OR c.fin<=clock_timestamp() OR (c.limite IS NOT NULL AND c.usos>=c.limite)
    THEN RETURN 'codigo_invalido'; END IF;
    SELECT i.id,i.estado,i.tratamiento_restringido,p.nacimiento,p.genero INTO persona
      FROM iglesia.persona p JOIN iglesia.integrante i ON i.id=p.id
      WHERE p.tipo_documento_id=p_tipo AND p.documento=p_documento FOR SHARE OF i,p;
    IF NOT FOUND OR persona.estado<>'activo' OR persona.tratamiento_restringido
      OR (e.edad_min IS NOT NULL AND extract(year FROM age((clock_timestamp() AT TIME ZONE
        coalesce((SELECT zona_horaria FROM iglesia.instancia WHERE id=1),'America/Bogota'))::date,persona.nacimiento))<e.edad_min)
      OR (e.edad_max IS NOT NULL AND extract(year FROM age((clock_timestamp() AT TIME ZONE
        coalesce((SELECT zona_horaria FROM iglesia.instancia WHERE id=1),'America/Bogota'))::date,persona.nacimiento))>e.edad_max)
      OR (coalesce(array_length(e.generos,1),0)>0 AND NOT persona.genero=ANY(e.generos))
      OR (e.seleccion_individual AND NOT EXISTS
        (SELECT 1 FROM iglesia.evento_elegible WHERE evento_id=p_evento AND integrante_id=persona.id))
    THEN RETURN 'integrante_no_elegible'; END IF;
    IF EXISTS(SELECT 1 FROM iglesia.inscripcion WHERE evento_id=p_evento AND integrante_id=persona.id AND estado='activa')
    THEN RETURN 'ya_inscrito'; END IF;
    SELECT * INTO pol FROM iglesia.politica_reserva WHERE evento_id=p_evento
      ORDER BY vigente_desde DESC,id DESC LIMIT 1;
    IF NOT FOUND THEN RETURN 'politica_invalida'; END IF;
    SELECT count(*) INTO ocupados FROM iglesia.inscripcion i WHERE i.evento_id=p_evento AND i.estado='activa'
      AND (i.cupo='asegurado' OR (i.cupo='temporal' AND i.vence>clock_timestamp()));
    IF e.capacidad IS NOT NULL AND ocupadoS>=e.capacidad AND pol.modalidad<>'minimo' THEN RETURN 'sin_cupos'; END IF;
    cupo := CASE pol.modalidad WHEN 'inmediata' THEN 'asegurado' WHEN 'temporal' THEN 'temporal'
      ELSE 'sin_asegurar' END;
    INSERT INTO iglesia.inscripcion(evento_id,integrante_id,politica_id,codigo_id,estado,cupo,vence,confirmada)
    VALUES(p_evento,persona.id,pol.id,c.id,'activa',cupo,
      CASE WHEN cupo='temporal' THEN clock_timestamp()+make_interval(hours=>pol.horas) END,
      CASE WHEN cupo='asegurado' THEN clock_timestamp() END) RETURNING id INTO ins;
    IF e.recaudo_id IS NOT NULL THEN
      INSERT INTO iglesia.participante(recaudo_id,integrante_id,inscripcion_id,estado,compromiso)
      SELECT e.recaudo_id,persona.id,ins,'activo',r.precio FROM iglesia.recaudo r WHERE r.id=e.recaudo_id;
    END IF;
    UPDATE iglesia.codigo SET usos=usos+1 WHERE id=c.id;
    INSERT INTO iglesia.codigo_uso(codigo_id,integrante_id) VALUES(c.id,persona.id);
    INSERT INTO iglesia.auditoria(rol,modulo,accion,entidad,entidad_id,despues,origen,resultado,correlacion)
    VALUES('publico','eventos','autoinscribir','inscripcion',ins::text,
      jsonb_build_object('evento_id',p_evento,'integrante_id',persona.id,'cupo',cupo),
      'web','exito',gen_random_uuid());
    RETURN 'ok';
END $$;

-- Reconcile seats when the pastoral dashboard is opened. Never move another reservation.
CREATE OR REPLACE FUNCTION acceso.actualizar_cupos_evento(p_sesion text,p_evento bigint)
RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; e iglesia.evento%ROWTYPE; fila record; ocupados int;
  minimo_efectivo numeric; cambios int := 0; nuevo text;
BEGIN
    SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral']);
    IF NOT FOUND THEN RETURN -1; END IF;
    SELECT * INTO e FROM iglesia.evento WHERE id=p_evento FOR UPDATE;
    IF NOT FOUND THEN RETURN -1; END IF;
    FOR fila IN
      SELECT i.id,i.cupo,i.vence,p.modalidad,p.minimo,pa.compromiso,
        coalesce((SELECT sum(CASE WHEN m.tipo IN ('abono','traslado_entrada') THEN m.monto ELSE -m.monto END)
          FROM iglesia.movimiento m WHERE m.participante_id=pa.id),0) AS abonado,
        coalesce((SELECT sum(CASE WHEN m.tipo IN ('abono','traslado_entrada') THEN m.monto ELSE -m.monto END)
          FROM iglesia.movimiento m WHERE m.participante_id=pa.id AND m.registrado<=i.vence),0) AS abonado_en_plazo
      FROM iglesia.inscripcion i JOIN iglesia.politica_reserva p ON p.id=i.politica_id
      LEFT JOIN iglesia.participante pa ON pa.inscripcion_id=i.id
      WHERE i.evento_id=p_evento AND i.estado='activa' ORDER BY i.id FOR UPDATE OF i
    LOOP
      minimo_efectivo := least(fila.minimo,coalesce(fila.compromiso,fila.minimo));
      nuevo := NULL;
      IF fila.modalidad IN ('minimo','temporal') AND fila.cupo='asegurado'
        AND fila.abonado<minimo_efectivo THEN nuevo := 'sin_asegurar'; END IF;
      IF fila.cupo='temporal' AND fila.vence<=clock_timestamp()
        THEN nuevo := 'vencida'; END IF;
      IF fila.cupo IN ('temporal','sin_asegurar') AND fila.abonado>=minimo_efectivo
        AND (fila.cupo<>'temporal' OR fila.vence>clock_timestamp() OR fila.abonado_en_plazo>=minimo_efectivo) THEN
        SELECT count(*) INTO ocupados FROM iglesia.inscripcion i WHERE i.evento_id=p_evento
          AND i.estado='activa' AND i.id<>fila.id
          AND (i.cupo='asegurado' OR (i.cupo='temporal' AND i.vence>clock_timestamp()));
        IF e.capacidad IS NULL OR ocupados<e.capacidad THEN nuevo := 'asegurado'; END IF;
      END IF;
      IF nuevo='vencida' THEN
        UPDATE iglesia.inscripcion SET estado='vencida',cupo='liberado' WHERE id=fila.id;
        UPDATE iglesia.participante SET estado='cancelado' WHERE inscripcion_id=fila.id AND estado='activo';
      ELSIF nuevo IS NOT NULL AND nuevo<>fila.cupo THEN
        UPDATE iglesia.inscripcion SET cupo=nuevo,
          confirmada=CASE WHEN nuevo='asegurado' THEN clock_timestamp() ELSE NULL END WHERE id=fila.id;
      ELSE CONTINUE;
      END IF;
      cambios := cambios+1;
      INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,antes,despues,origen,resultado,correlacion)
      VALUES(actor.id,actor.rol,'eventos','reevaluar_cupo','inscripcion',fila.id::text,
        jsonb_build_object('cupo',fila.cupo),jsonb_build_object('cupo',coalesce(nullif(nuevo,'vencida'),'liberado')),
        'sistema','exito',gen_random_uuid());
    END LOOP;
    RETURN cambios;
END $$;

REVOKE ALL ON FUNCTION acceso.crear_recaudo_evento(text,jsonb),acceso.recaudos_para_evento(text),
  acceso.listar_eventos(text,int,int),acceso.detalle_evento(text,bigint),
  acceso.guardar_evento(text,bigint,jsonb),acceso.estado_evento(text,bigint,text,text),
  acceso.politica_evento(text,bigint,text,numeric,int,text),
  acceso.inscribir_evento(text,bigint,bigint,text),
  acceso.gestionar_inscripcion(text,bigint,text,text,int),acceso.evento_autonomo(bigint),
  acceso.autoinscribir_evento(bigint,text,bigint,text),acceso.actualizar_cupos_evento(text,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.crear_recaudo_evento(text,jsonb),acceso.recaudos_para_evento(text),
  acceso.listar_eventos(text,int,int),acceso.detalle_evento(text,bigint),
  acceso.guardar_evento(text,bigint,jsonb),acceso.estado_evento(text,bigint,text,text),
  acceso.politica_evento(text,bigint,text,numeric,int,text),
  acceso.inscribir_evento(text,bigint,bigint,text),
  acceso.gestionar_inscripcion(text,bigint,text,text,int),acceso.evento_autonomo(bigint),
  acceso.autoinscribir_evento(bigint,text,bigint,text),acceso.actualizar_cupos_evento(text,bigint) TO abonos_app;
COMMIT;
