BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- RN-050/051. Sólo los roles operativos pueden consultar catálogos de importación.
CREATE OR REPLACE FUNCTION acceso.catalogos_importacion(p_sesion text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record;
BEGIN
 SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral','operador']);
 IF NOT FOUND THEN RETURN NULL; END IF;
 RETURN jsonb_build_object(
  'documentos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nombre',nombre) ORDER BY nombre),'[]'::jsonb) FROM iglesia.tipo_documento WHERE activo),
  'ministerios',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nombre',nombre) ORDER BY nombre),'[]'::jsonb) FROM iglesia.ministerio WHERE activo),
  'medios',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nombre',nombre) ORDER BY nombre),'[]'::jsonb) FROM iglesia.medio_pago WHERE activo),
  'recaudos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nombre',nombre,'modalidad',modalidad) ORDER BY nombre),'[]'::jsonb) FROM iglesia.recaudo WHERE estado='activo'),
  'politica',(SELECT jsonb_build_object('id',id,'version',version) FROM iglesia.politica_privacidad WHERE publicada<=clock_timestamp() ORDER BY publicada DESC,id DESC LIMIT 1),
  'zona',(SELECT zona_horaria FROM iglesia.instancia WHERE id=1),
  'moneda',(SELECT moneda FROM iglesia.instancia WHERE id=1));
END $$;

-- Aislada del cliente: este validador es invocado desde el servidor con filas
-- obtenidas del XLSX. Revalidamos al confirmar sin confiar en la vista previa.
CREATE OR REPLACE FUNCTION acceso.validar_fila_importacion(
 p_tipo text, p_datos jsonb, p_edad int DEFAULT 18)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE d jsonb:=p_datos; errores jsonb:='[]'::jsonb; avisos jsonb:='[]'::jsonb;
 doc bigint; persona bigint; participante bigint;
 evento iglesia.evento%ROWTYPE; fecha date; importe_importado numeric; edad int; pol bigint;
 ministerios bigint[]:='{}'; nombre_m text; id_m bigint; fecha_ingreso date;
BEGIN
 SELECT id INTO doc FROM iglesia.tipo_documento
 WHERE lower(nombre)=lower(btrim(d->>'tipo_documento')) AND activo ORDER BY id LIMIT 1;
 IF doc IS NULL THEN errores:=errores||'"Tipo de documento no disponible"'::jsonb; END IF;
 IF nullif(btrim(coalesce(d->>'documento','')),'') IS NULL THEN
   errores:=errores||'"Documento obligatorio"'::jsonb;
 ELSIF length(d->>'documento')>80 THEN
   errores:=errores||'"Documento demasiado largo (máximo 80 caracteres)"'::jsonb;
 END IF;
 IF coalesce((d->>'documento_numerico')::boolean,false) THEN
   errores:=errores||'"El documento debe escribirse como texto para conservar ceros iniciales"'::jsonb;
 END IF;
 IF p_tipo='integrantes' THEN
   SELECT id INTO pol FROM iglesia.politica_privacidad WHERE publicada<=clock_timestamp()
   ORDER BY publicada DESC,id DESC LIMIT 1;
   IF pol IS NULL THEN errores:=errores||'"No hay política de privacidad vigente"'::jsonb; END IF;
   IF EXISTS(SELECT 1 FROM iglesia.persona WHERE documento=d->>'documento') THEN
      errores:=errores||'"Integrante o documento ya existente: solo inserción"'::jsonb;
   END IF;
   IF nullif(btrim(coalesce(d->>'nombres','')),'') IS NULL OR
      nullif(btrim(coalesce(d->>'apellidos','')),'') IS NULL THEN
      errores:=errores||'"Nombres y apellidos obligatorios"'::jsonb;
   END IF;
   IF length(coalesce(d->>'nombres',''))>80 OR length(coalesce(d->>'apellidos',''))>80
     OR length(coalesce(d->>'telefono',''))>80 OR length(coalesce(d->>'correo',''))>254 THEN
       errores:=errores||'"Campo de texto excede la longitud permitida"'::jsonb;
   END IF;
   BEGIN fecha:=nullif(d->>'nacimiento','')::date;
   EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN fecha:=NULL; END;
   edad:=CASE WHEN fecha IS NULL THEN NULL ELSE extract(year FROM age(current_date,fecha))::int END;
   IF fecha IS NULL OR fecha>current_date THEN
      errores:=errores||'"Fecha de nacimiento inválida"'::jsonb;
   ELSIF edad<p_edad THEN
      errores:=errores||'"Los menores requieren el proceso de autorización específico"'::jsonb;
   END IF;
   IF (d->>'genero') NOT IN ('F','M','NR') THEN
      errores:=errores||'"Género debe ser F, M o NR"'::jsonb;
   END IF;
   IF d->>'aceptacion'<>'SI' OR (d->>'medio') NOT IN ('presencial','digital') THEN
      errores:=errores||'"Se requiere constancia de consentimiento SI y medio válido"'::jsonb;
   END IF;
   IF nullif(d->>'correo','') IS NOT NULL AND d->>'correo' !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' THEN
     errores:=errores||'"Correo electrónico no válido"'::jsonb;
   END IF;
   BEGIN fecha_ingreso:=nullif(d->>'ingreso','')::date;
   EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN
     fecha_ingreso:=NULL;
     errores:=errores||'"Fecha de ingreso inválida"'::jsonb;
   END;
   IF fecha_ingreso>current_date THEN errores:=errores||'"Fecha de ingreso futura"'::jsonb; END IF;
   IF fecha IS NOT NULL AND fecha_ingreso IS NOT NULL AND fecha_ingreso<fecha THEN
     errores:=errores||'"Ingreso anterior al nacimiento"'::jsonb;
   END IF;
   FOR nombre_m IN SELECT btrim(x) FROM regexp_split_to_table(coalesce(d->>'ministerios',''),',') x
   LOOP
     IF nombre_m='' THEN CONTINUE; END IF;
     SELECT id INTO id_m FROM iglesia.ministerio WHERE lower(nombre)=lower(nombre_m) AND activo LIMIT 1;
     IF id_m IS NULL THEN errores:=errores||to_jsonb('Ministerio desconocido: '||nombre_m);
     ELSIF id_m=ANY(ministerios) THEN errores:=errores||to_jsonb('Ministerio repetido: '||nombre_m);
     ELSE ministerios:=array_append(ministerios,id_m); END IF;
   END LOOP;
   d:=d||jsonb_build_object('tipo_documento_id',doc,'politica_id',pol,'ministerio_ids',to_jsonb(ministerios));
 ELSIF p_tipo='abonos' THEN
   SELECT p.id INTO persona FROM iglesia.persona p JOIN iglesia.integrante i ON i.id=p.id
   WHERE p.tipo_documento_id=doc AND p.documento=d->>'documento' AND i.estado='activo'
     AND NOT i.tratamiento_restringido;
   IF persona IS NULL THEN
     errores:=errores||'"Integrante inexistente o no activo"'::jsonb;
   END IF;
   SELECT pa.id INTO participante FROM iglesia.participante pa
   JOIN iglesia.recaudo r ON r.id=pa.recaudo_id
   WHERE pa.integrante_id=persona AND pa.recaudo_id=(d->>'recaudo_id')::bigint
      AND pa.estado='activo' AND r.estado='activo'
      AND (r.fin IS NULL OR r.fin>clock_timestamp());
   IF participante IS NULL THEN
     errores:=errores||'"Participante no inscrito o recaudo inactivo"'::jsonb;
   END IF;
   SELECT e.* INTO evento FROM iglesia.evento e WHERE e.recaudo_id=(d->>'recaudo_id')::bigint;
   IF FOUND AND NOT EXISTS(SELECT 1 FROM iglesia.inscripcion x JOIN iglesia.participante pa ON pa.inscripcion_id=x.id
     WHERE pa.id=participante AND x.evento_id=evento.id AND x.estado='activa') THEN
     errores:=errores||'"Integrante no inscrito activamente en el evento"'::jsonb;
   END IF;
   IF NOT EXISTS(SELECT 1 FROM iglesia.medio_pago WHERE id=(d->>'medio_id')::bigint AND activo) THEN
     errores:=errores||'"Medio de pago no disponible"'::jsonb;
   END IF;
   BEGIN fecha:=nullif(d->>'fecha_recepcion','')::date;
   EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN fecha:=NULL; END;
   BEGIN importe_importado:=nullif(d->>'monto','')::numeric;
   EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range THEN importe_importado:=NULL; END;
   IF fecha IS NULL OR fecha>current_date THEN errores:=errores||'"Fecha de recepción inválida o futura"'::jsonb; END IF;
   IF importe_importado IS NULL OR importe_importado<=0 OR importe_importado>9999999999999999.99 OR scale(importe_importado)>2 THEN
     errores:=errores||'"Monto positivo con máximo dos decimales requerido"'::jsonb;
   END IF;
   IF length(coalesce(d->>'referencia',''))>200 OR length(coalesce(d->>'notas',''))>2000
     OR length(coalesce(d->>'justificacion',''))>1000 THEN
     errores:=errores||'"Referencia, notas o justificación demasiado extensas"'::jsonb;
   END IF;
   IF coalesce((d->>'sin_cupo_invalido')::boolean,false) THEN
     errores:=errores||'"sin_cupo debe ser SI o NO"'::jsonb;
   END IF;
   IF coalesce((d->>'hora_recepcion_invalida')::boolean,false) THEN
     errores:=errores||'"Hora de recepción inválida; utilice HH:MM"'::jsonb;
   END IF;
   IF d->>'precision_recepcion'='EXACT' AND
     (d->>'recepcion_original')::timestamptz>clock_timestamp() THEN
     errores:=errores||'"La recepción no puede ser futura"'::jsonb;
   END IF;
   IF coalesce((d->>'sin_cupo')::boolean,false) AND nullif(btrim(coalesce(d->>'justificacion','')),'') IS NULL THEN
     errores:=errores||'"La excepción sin cupo requiere justificación"'::jsonb;
   END IF;
   IF persona IS NOT NULL AND fecha IS NOT NULL AND importe_importado IS NOT NULL AND EXISTS(
       SELECT 1 FROM iglesia.movimiento m WHERE m.beneficiario_id=persona AND m.recaudo_id=(d->>'recaudo_id')::bigint
        AND m.monto=importe_importado AND m.tipo='abono' AND coalesce(m.fecha_recepcion,
          (m.recepcion_original AT TIME ZONE (SELECT zona_horaria FROM iglesia.instancia WHERE id=1))::date)=fecha
   ) THEN avisos:=avisos||'"Coincidencia de integrante, fecha e importe con otro abono"'::jsonb; END IF;
   d:=d||jsonb_build_object('pagador_id',persona,'participante_id',participante);
 ELSE
   errores:=errores||'"Tipo de importación inválido"'::jsonb;
 END IF;
 RETURN jsonb_build_object('datos',d,'errores',errores,'advertencias',avisos);
END $$;

CREATE OR REPLACE FUNCTION acceso.previsualizar_lote_importacion(
 p_sesion text,p_tipo text,p_archivo text,p_sha text,p_filas jsonb,p_edad int)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; nuevo_lote bigint; fila record; validacion jsonb; total_errores int:=0;
 total_avisos int:=0; visto text[]:='{}'; clave text; errores jsonb; advertencias jsonb;
 reservas_simuladas jsonb:='{}'::jsonb; id_evento bigint; limite_cupo int;
 cupo_actual text; modo_reserva text; minimo_reserva numeric; compromiso_reserva numeric;
 abonado_actual numeric; ocupados bigint; reservados int;
BEGIN
 SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral','operador']);
 IF NOT FOUND THEN RAISE EXCEPTION 'No autorizado' USING ERRCODE='42501'; END IF;
 IF p_tipo NOT IN ('integrantes','abonos') OR jsonb_typeof(p_filas)<>'array'
   OR jsonb_array_length(p_filas) NOT BETWEEN 1 AND 500 OR length(p_archivo)>180 THEN
   RAISE EXCEPTION 'Archivo inválido' USING ERRCODE='22023';
 END IF;
 IF EXISTS(SELECT 1 FROM iglesia.lote WHERE sha256=p_sha) THEN
   RAISE EXCEPTION 'Este archivo ya fue cargado previamente' USING ERRCODE='23505';
 END IF;
 INSERT INTO iglesia.lote(tipo,sha256,archivo,estado,usuario_id)
 VALUES(p_tipo,p_sha,p_archivo,'previo',actor.id) RETURNING id INTO nuevo_lote;
 FOR fila IN SELECT (x.value->>'numero')::int AS numero,x.value->'datos' AS datos
   FROM jsonb_array_elements(p_filas) x ORDER BY (x.value->>'numero')::int
 LOOP
   validacion:=acceso.validar_fila_importacion(p_tipo,fila.datos,p_edad);
   errores:=validacion->'errores'; advertencias:=validacion->'advertencias';
   clave:=CASE WHEN p_tipo='integrantes' THEN lower(fila.datos->>'documento')
     ELSE concat_ws('|',lower(fila.datos->>'documento'),fila.datos->>'recaudo_id',
       fila.datos->>'fecha_recepcion',fila.datos->>'monto') END;
   IF clave=ANY(visto) THEN
     IF p_tipo='integrantes' THEN errores:=errores||'"Documento repetido dentro del archivo"'::jsonb;
     ELSE advertencias:=advertencias||'"Coincidencia de integrante, fecha e importe dentro del archivo"'::jsonb;
     END IF;
   END IF;
   visto:=array_append(visto,clave);

   -- Simular prioridad del último cupo sin modificar la inscripción.
   -- Las recepciones sin hora no aseguran cupos, conforme a RN-FH-09.
   IF p_tipo='abonos' AND jsonb_array_length(errores)=0 THEN
     id_evento:=NULL;
     SELECT e.id,e.capacidad,i.cupo,pr.modalidad,pr.minimo,pa.compromiso,sp.abonado
       INTO id_evento,limite_cupo,cupo_actual,modo_reserva,minimo_reserva,
         compromiso_reserva,abonado_actual
     FROM iglesia.participante pa
     JOIN iglesia.inscripcion i ON i.id=pa.inscripcion_id
     JOIN iglesia.evento e ON e.id=i.evento_id
     JOIN iglesia.politica_reserva pr ON pr.id=i.politica_id
     LEFT JOIN iglesia.saldo_participante sp ON sp.id=pa.id
     WHERE pa.id=(validacion->'datos'->>'participante_id')::bigint;
     IF id_evento IS NOT NULL THEN
       SELECT count(*) INTO ocupados FROM iglesia.inscripcion x
       WHERE x.evento_id=id_evento AND x.estado='activa'
         AND (x.cupo='asegurado' OR (x.cupo='temporal' AND x.vence>clock_timestamp()));
       reservados:=coalesce((reservas_simuladas->>id_evento::text)::int,0);
       IF cupo_actual IN ('sin_asegurar','liberado') AND limite_cupo IS NOT NULL
         AND ocupados+reservados>=limite_cupo THEN
         IF NOT coalesce((fila.datos->>'sin_cupo')::boolean,false) THEN
           errores:=errores||'"El evento no tiene cupos: marque la excepción y justifíquela"'::jsonb;
         ELSE
           advertencias:=advertencias||'"Recepción excepcional: el dinero no asegura un cupo nuevo"'::jsonb;
         END IF;
       ELSIF cupo_actual IN ('sin_asegurar','liberado')
          AND NOT coalesce((fila.datos->>'sin_cupo')::boolean,false)
          AND fila.datos->>'precision_recepcion'='EXACT'
          AND (modo_reserva='inmediata' OR
             coalesce(abonado_actual,0)+(fila.datos->>'monto')::numeric >=
             least(minimo_reserva,coalesce(compromiso_reserva,minimo_reserva)))
           AND limite_cupo IS NOT NULL THEN
         reservas_simuladas:=jsonb_set(reservas_simuladas,ARRAY[id_evento::text],
           to_jsonb(reservados+1));
       END IF;
     END IF;
   END IF;
   INSERT INTO iglesia.lote_fila(lote_id,numero,datos,errores,advertencias,justificacion)
   VALUES(nuevo_lote,fila.numero,validacion->'datos',errores,advertencias,
     nullif(fila.datos->>'justificacion',''));
   total_errores:=total_errores+jsonb_array_length(errores);
   total_avisos:=total_avisos+jsonb_array_length(advertencias);
 END LOOP;
 INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,origen,resultado,correlacion)
 VALUES(actor.id,actor.rol,'importaciones','previsualizar_'||p_tipo,'lote',nuevo_lote::text,'excel','exito',gen_random_uuid());
 RETURN jsonb_build_object('id',nuevo_lote,'tipo',p_tipo,'filas',
  (SELECT jsonb_agg(jsonb_build_object('numero',lf.numero,'datos',lf.datos,'errores',lf.errores,
       'advertencias',lf.advertencias,'justificacion',lf.justificacion) ORDER BY lf.numero)
   FROM iglesia.lote_fila lf WHERE lf.lote_id=nuevo_lote),
  'errores',total_errores,'advertencias',total_avisos);
END $$;

CREATE OR REPLACE FUNCTION acceso.detalle_lote_importacion(p_sesion text,p_id bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('id',l.id,'tipo',l.tipo,'archivo',l.archivo,'estado',l.estado,
   'creado',l.creado,'confirmado',l.confirmado,'filas',
   (SELECT coalesce(jsonb_agg(jsonb_build_object('numero',lf.numero,'datos',lf.datos,
     'errores',lf.errores,'advertencias',lf.advertencias,'justificacion',lf.justificacion)
     ORDER BY lf.numero),'[]'::jsonb) FROM iglesia.lote_fila lf WHERE lf.lote_id=l.id))
 FROM iglesia.lote l
 WHERE l.id=p_id AND EXISTS(SELECT 1 FROM acceso.sesion_activa(p_sesion) s
   WHERE s.rol IN ('pastoral','operador'))
$$;

REVOKE ALL ON FUNCTION acceso.catalogos_importacion(text),
 acceso.validar_fila_importacion(text,jsonb,int),
 acceso.previsualizar_lote_importacion(text,text,text,text,jsonb,int),
 acceso.detalle_lote_importacion(text,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.catalogos_importacion(text),
 acceso.validar_fila_importacion(text,jsonb,int),
 acceso.previsualizar_lote_importacion(text,text,text,text,jsonb,int),
 acceso.detalle_lote_importacion(text,bigint) TO abonos_app;
COMMIT;
