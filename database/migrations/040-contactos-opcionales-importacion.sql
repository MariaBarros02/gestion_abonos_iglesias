BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Compatibilidad con integrantes manuales: los campos opcionales vacíos se
-- persisten como NULL, nunca como cadenas vacías que invaliden el listado.
-- RN-050/RN-051: todo el lote se confirma en una sola transacción.
-- Un error produce RAISE EXCEPTION y revierte la totalidad, incluso la auditoría.
CREATE OR REPLACE FUNCTION acceso.confirmar_lote_importacion(
 p_sesion text,p_lote bigint,p_aceptadas jsonb,p_mayoria int,p_zona text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; lote iglesia.lote%ROWTYPE; fila record; validacion jsonb;
 datos jsonb; errores jsonb; avisos_validacion jsonb; motivo text; confirma boolean;
 importe jsonb; id_integrante bigint; id_movimiento bigint; evento_actual_id bigint;
 inscripcion iglesia.inscripcion%ROWTYPE; minimo numeric; abonado numeric;
 ocupados bigint; capacidad int; filas_confirmadas int:=0; asignados int:=0; excepciones int:=0;
BEGIN
 SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral','operador']);
 IF NOT FOUND THEN RAISE EXCEPTION 'No autorizado' USING ERRCODE='42501'; END IF;
 SELECT * INTO lote FROM iglesia.lote WHERE id=p_lote FOR UPDATE;
 IF NOT FOUND OR lote.usuario_id<>actor.id OR lote.estado<>'previo' THEN
    RAISE EXCEPTION 'El lote no está disponible para confirmar' USING ERRCODE='22023';
 END IF;
 IF jsonb_typeof(p_aceptadas)<>'object' THEN
    RAISE EXCEPTION 'Las advertencias requieren confirmación explícita' USING ERRCODE='22023';
 END IF;

 -- Primer pase: reválida de todas las filas antes de cualquier inserción.
 -- Las advertencias se aceptan con una justificación por número de fila.
 FOR fila IN SELECT * FROM iglesia.lote_fila WHERE lote_id=p_lote ORDER BY numero
 LOOP
   IF jsonb_array_length(coalesce(fila.errores,'[]'::jsonb))>0 THEN
     RAISE EXCEPTION 'La fila % contiene errores y no puede confirmarse',fila.numero USING ERRCODE='22023';
   END IF;
   validacion:=acceso.validar_fila_importacion(lote.tipo,fila.datos,p_mayoria);
   errores:=validacion->'errores'; avisos_validacion:=validacion->'advertencias';
   IF jsonb_array_length(errores)>0 THEN
      RAISE EXCEPTION 'La fila % dejó de ser válida: %',fila.numero,errores USING ERRCODE='22023';
   END IF;
   IF jsonb_array_length(coalesce(fila.advertencias,'[]'::jsonb))>0 OR
       jsonb_array_length(avisos_validacion)>0 THEN
     motivo:=nullif(btrim(coalesce(p_aceptadas->>fila.numero::text,'')),'');
     IF motivo IS NULL OR length(motivo)<5 OR length(motivo)>500 THEN
       RAISE EXCEPTION 'La fila % tiene una advertencia; confirme y justifique su revisión',fila.numero USING ERRCODE='22023';
     END IF;
     UPDATE iglesia.lote_fila SET justificacion=concat_ws(' | ',nullif(justificacion,''),motivo),
       advertencias=coalesce(fila.advertencias,'[]'::jsonb)||avisos_validacion
     WHERE lote_id=p_lote AND numero=fila.numero;
   END IF;
 END LOOP;

 FOR fila IN SELECT * FROM iglesia.lote_fila WHERE lote_id=p_lote ORDER BY numero
 LOOP
   datos:=fila.datos;
   IF lote.tipo='integrantes' THEN
     -- La función existente impone mayoría de edad, privacidad, duplicados
     -- y catálogos; no se omite ninguna de esas verificaciones.
     SELECT acceso.guardar_integrante(p_sesion,NULL,
       datos||jsonb_build_object(
         'ingreso',nullif(btrim(coalesce(datos->>'ingreso','')),''),
         'telefono',nullif(btrim(coalesce(datos->>'telefono','')),''),
         'correo',nullif(btrim(coalesce(datos->>'correo','')),''),
         'medio',datos->>'medio','politica_id',
         (SELECT id FROM iglesia.politica_privacidad WHERE publicada<=clock_timestamp()
          ORDER BY publicada DESC,id DESC LIMIT 1)),p_mayoria,p_zona)
       INTO id_integrante;
     IF id_integrante IS NULL OR id_integrante<0 THEN
       RAISE EXCEPTION 'No se pudo insertar integrante en la fila % (código %)',
         fila.numero,id_integrante USING ERRCODE='22023';
     END IF;
   ELSE
     -- Bloquear primero el evento (convención existente de cupos), para que
     -- el orden confirmado del Excel sea el orden efectivo de las filas.
     SELECT e.id INTO evento_actual_id FROM iglesia.evento e WHERE e.recaudo_id=(datos->>'recaudo_id')::bigint;
     IF evento_actual_id IS NOT NULL THEN
       PERFORM 1 FROM iglesia.evento WHERE id=evento_actual_id FOR UPDATE;
       SELECT i.* INTO inscripcion FROM iglesia.inscripcion i
       JOIN iglesia.participante p ON p.inscripcion_id=i.id
       WHERE p.id=(datos->>'participante_id')::bigint FOR UPDATE OF i;
       IF NOT FOUND OR inscripcion.estado<>'activa' THEN
         RAISE EXCEPTION 'La fila % perdió su inscripción activa',fila.numero USING ERRCODE='22023';
       END IF;
     END IF;
     SELECT acceso.operar_abono(p_sesion,'registrar',
       (datos-'justificacion')||jsonb_build_object('lote_id',p_lote,'fila',fila.numero,
         'tipo_pagador','integrante','motivo',nullif(datos->>'justificacion','')))
       INTO importe;
     IF importe ? 'error' OR NOT importe ? 'id' THEN
       RAISE EXCEPTION 'No se pudo registrar abono en fila %: %',fila.numero,importe USING ERRCODE='22023';
     END IF;
     id_movimiento:=(importe->>'id')::bigint;
     IF evento_actual_id IS NOT NULL AND NOT coalesce((datos->>'sin_cupo')::boolean,false)
        AND inscripcion.cupo IN ('sin_asegurar','liberado') THEN
       -- Un abono puede asegurar el cupo mediante las reglas ya implementadas.
       -- No crear un segundo asiento ni auditar dos veces la misma transición.
       IF EXISTS (SELECT 1 FROM iglesia.inscripcion actual
         WHERE actual.id=inscripcion.id AND actual.cupo='asegurado') THEN
         asignados:=asignados+1;
       ELSE
       SELECT CASE WHEN pr.modalidad='inmediata' THEN 0
         ELSE least(pr.minimo,coalesce(p.compromiso,pr.minimo)) END
         INTO minimo FROM iglesia.politica_reserva pr
         JOIN iglesia.participante p ON p.inscripcion_id=inscripcion.id
         WHERE pr.id=inscripcion.politica_id;
       SELECT sp.abonado INTO abonado FROM iglesia.saldo_participante sp
       WHERE sp.id=(datos->>'participante_id')::bigint;
       SELECT e.capacidad INTO capacidad FROM iglesia.evento e WHERE e.id=evento_actual_id;
       SELECT count(*) INTO ocupados FROM iglesia.inscripcion x WHERE x.evento_id=evento_actual_id
         AND x.estado='activa' AND
         (x.cupo='asegurado' OR (x.cupo='temporal' AND x.vence>clock_timestamp()));
       IF abonado>=coalesce(minimo,0) AND (capacidad IS NULL OR ocupados<capacidad) THEN
         UPDATE iglesia.inscripcion SET cupo='asegurado',confirmada=clock_timestamp()
         WHERE id=inscripcion.id AND estado='activa';
         asignados:=asignados+1;
         INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,
          antes,despues,origen,resultado,correlacion)
         VALUES(actor.id,actor.rol,'importaciones','asegurar_cupo','inscripcion',inscripcion.id::text,
           jsonb_build_object('cupo',inscripcion.cupo),
           jsonb_build_object('cupo','asegurado','lote_id',p_lote,'fila',fila.numero),
           'excel','exito',gen_random_uuid());
       END IF;
       END IF;
     END IF;
     IF coalesce((datos->>'sin_cupo')::boolean,false) THEN excepciones:=excepciones+1; END IF;
   END IF;
   filas_confirmadas:=filas_confirmadas+1;
 END LOOP;
 UPDATE iglesia.lote SET estado='confirmado',confirmado=clock_timestamp() WHERE id=p_lote;
 INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,
   despues,origen,resultado,correlacion)
 VALUES(actor.id,actor.rol,'importaciones','confirmar_'||lote.tipo,'lote',p_lote::text,
   jsonb_build_object('filas',filas_confirmadas,'cupos_asignados',asignados,'excepciones_sin_cupo',excepciones),
   'excel','exito',gen_random_uuid());
 RETURN jsonb_build_object('id',p_lote,'estado','confirmado','tipo',lote.tipo,
   'filas',filas_confirmadas,'cupos_asignados',asignados,'excepciones_sin_cupo',excepciones);
END $$;

REVOKE ALL ON FUNCTION acceso.confirmar_lote_importacion(text,bigint,jsonb,int,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.confirmar_lote_importacion(text,bigint,jsonb,int,text) TO abonos_app;
COMMIT;
