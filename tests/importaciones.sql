BEGIN;
DO $$
DECLARE actor_persona bigint; actor_id bigint; tipo bigint; tipo_nombre text;
  categoria bigint; medio bigint; recaudo bigint; event_id bigint;
  policy bigint; pa bigint; pb bigint; ia bigint; ib bigint; ppa bigint; ppb bigint;
  lot jsonb; confirmed jsonb; batch bigint; row_data jsonb; payload jsonb;
  ministerio_prueba bigint; segundo_ministerio bigint; contador int;
  token text := 'importaciones-sesion-actor';
BEGIN
 INSERT INTO iglesia.tipo_documento(nombre) VALUES('Documento para importación') RETURNING id,nombre INTO tipo,tipo_nombre;
 INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
 VALUES(tipo,'importaciones-actor','Actor','Importación','1975-01-01','NR') RETURNING id INTO actor_persona;
 INSERT INTO iglesia.usuario(persona_id,correo,hash_clave,rol,estado)
 VALUES(actor_persona,'importaciones-actor@example.test','hash-prueba','operador','activo') RETURNING id INTO actor_id;
 INSERT INTO iglesia.sesion(usuario_id,hash_token,vence)
 VALUES(actor_id,token,clock_timestamp()+interval '20 minutes');
 INSERT INTO iglesia.politica_privacidad(version,contenido,publicada,autor_id)
 VALUES('prueba-importaciones','Consentimiento para prueba',clock_timestamp()-interval '5 minutes',actor_id);
 INSERT INTO iglesia.categoria(nombre) VALUES('Categoría importaciones') RETURNING id INTO categoria;
 INSERT INTO iglesia.medio_pago(nombre) VALUES('Medio importaciones') RETURNING id INTO medio;
 INSERT INTO iglesia.recaudo(nombre,categoria_id,modalidad,precio,estado)
 VALUES('Retiro importado',categoria,'fijo',500,'activo') RETURNING id INTO recaudo;
 INSERT INTO iglesia.evento(recaudo_id,nombre,inicio,fin,inscripcion_inicio,inscripcion_fin,estado,capacidad)
 VALUES(recaudo,'Evento importado',clock_timestamp()+interval '5 days',clock_timestamp()+interval '6 days',
   clock_timestamp()-interval '1 day',clock_timestamp()+interval '2 days','activo',1)
 RETURNING id INTO event_id;
 INSERT INTO iglesia.politica_reserva(evento_id,modalidad,minimo)
 VALUES(event_id,'minimo',100) RETURNING id INTO policy;
 INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
 VALUES(tipo,'importado-a','Primero','Prueba','1980-01-01','NR') RETURNING id INTO pa;
 INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
 VALUES(tipo,'importado-b','Segundo','Prueba','1982-01-01','NR') RETURNING id INTO pb;
 INSERT INTO iglesia.integrante(id,estado) VALUES(pa,'activo'),(pb,'activo');
 INSERT INTO iglesia.inscripcion(evento_id,integrante_id,politica_id,estado,cupo)
 VALUES(event_id,pa,policy,'activa','sin_asegurar') RETURNING id INTO ia;
 INSERT INTO iglesia.inscripcion(evento_id,integrante_id,politica_id,estado,cupo)
 VALUES(event_id,pb,policy,'activa','sin_asegurar') RETURNING id INTO ib;
 INSERT INTO iglesia.participante(recaudo_id,integrante_id,inscripcion_id,estado,compromiso)
 VALUES(recaudo,pa,ia,'activo',500) RETURNING id INTO ppa;
 INSERT INTO iglesia.participante(recaudo_id,integrante_id,inscripcion_id,estado,compromiso)
 VALUES(recaudo,pb,ib,'activo',500) RETURNING id INTO ppb;

 IF acceso.catalogos_importacion(token)->'documentos' IS NULL THEN
   RAISE EXCEPTION 'Catálogos de importación no disponibles'; END IF;

 -- RN-050: la vista previa detecta duplicación; confirmar no modifica nada.
 row_data:=jsonb_build_object('tipo_documento',tipo_nombre,'documento','importado-a',
   'nombres','Duplicado','apellidos','Prueba','nacimiento','1990-01-01',
   'genero','NR','medio','presencial','aceptacion','SI','ministerios','');
 lot:=acceso.previsualizar_lote_importacion(token,'integrantes','invalido.xlsx',
   'sha-invalido-integrantes',jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data)),18);
 IF (lot->>'errores')::int=0 THEN RAISE EXCEPTION 'Duplicado no detectado'; END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Confirmó integrante duplicado';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;

 row_data:=jsonb_build_object('tipo_documento',tipo_nombre,'documento','importado-nuevo',
   'nombres','Nuevo','apellidos','Integrante','nacimiento','1990-01-01',
   'genero','NR','medio','presencial','aceptacion','SI','ministerios','',
   'ingreso','2020-01-01','correo','','telefono','');
 lot:=acceso.previsualizar_lote_importacion(token,'integrantes','integrantes.xlsx',
   'sha-nuevo-integrantes',jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data)),18);
 IF (lot->>'errores')::int<>0 THEN RAISE EXCEPTION 'Fila válida rechazada: %',lot; END IF;
 IF (acceso.recuperar_vista_previa_importacion(token,'integrantes','sha-nuevo-integrantes')->>'id')::bigint
    IS DISTINCT FROM (lot->>'id')::bigint THEN
   RAISE EXCEPTION 'No se recuperó la vista previa propia del archivo';
 END IF;
 confirmed:=acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
 IF acceso.recuperar_vista_previa_importacion(token,'integrantes','sha-nuevo-integrantes') IS NOT NULL THEN
   RAISE EXCEPTION 'Una importación confirmada no debe recuperarse como vista previa';
 END IF;
 IF confirmed->>'estado'<>'confirmado' OR NOT EXISTS (
    SELECT 1 FROM iglesia.persona p JOIN iglesia.integrante i ON i.id=p.id
      JOIN iglesia.consentimiento c ON c.integrante_id=i.id
      WHERE p.documento='importado-nuevo' AND c.estado='aceptado'
 ) THEN RAISE EXCEPTION 'Importación de integrante incompleta'; END IF;
 -- Las funciones del endpoint de Integrantes deben consultar los importados.
 IF NOT EXISTS (SELECT 1 FROM acceso.listar_integrantes(
    token,'{}'::jsonb,NULL,0,'America/Bogota',false)
    WHERE documento='importado-nuevo')
   OR acceso.total_integrantes(token,'{}'::jsonb,'America/Bogota')<1 THEN
   RAISE EXCEPTION 'La importación no aparece en el listado de Integrantes';
 END IF;
 BEGIN
   PERFORM acceso.previsualizar_lote_importacion(token,'integrantes','repetido.xlsx',
     'sha-nuevo-integrantes',jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data)),18);
   RAISE EXCEPTION 'Se aceptó el mismo archivo dos veces';
 EXCEPTION WHEN unique_violation THEN NULL;
 END;

 -- Regresión: la plantilla permite dejar ingreso vacío. Conservar NULL en SQL.
 INSERT INTO iglesia.ministerio(nombre) VALUES('Música de prueba') RETURNING id INTO ministerio_prueba;
 INSERT INTO iglesia.ministerio(nombre) VALUES('Enseñanza de prueba') RETURNING id INTO segundo_ministerio;
 payload:='[]'::jsonb;
 FOR contador IN 1..5 LOOP
   row_data:=jsonb_build_object(
     'tipo_documento',tipo_nombre,'documento',lpad(contador::text,8,'0'),
     'nombres','María','apellidos','Importación '||contador,
     'nacimiento','1992-03-01','genero','NR','telefono','','correo','',
     'ingreso','', 'ministerios',CASE WHEN contador=1 THEN 'Música de prueba, Enseñanza de prueba' ELSE '' END,
     'medio','presencial','aceptacion','SI');
   payload:=payload||jsonb_build_array(jsonb_build_object('numero',contador+1,'datos',row_data));
 END LOOP;
 lot:=acceso.previsualizar_lote_importacion(token,'integrantes','cinco-integrantes.xlsx',
   'sha-cinco-integrantes-ceros-y-fechas',payload,18);
 IF (lot->>'errores')::int<>0 THEN RAISE EXCEPTION 'Cinco integrantes válidos rechazados: %',lot; END IF;
 confirmed:=acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
 IF (confirmed->>'filas')::int<>5 OR
    (SELECT count(*) FROM iglesia.persona p JOIN iglesia.integrante i ON i.id=p.id
       WHERE p.documento ~ '^0000000[1-5]$')<>5 OR
    EXISTS (SELECT 1 FROM iglesia.persona p JOIN iglesia.integrante i ON i.id=p.id
       WHERE p.documento ~ '^0000000[1-5]$' AND i.ingreso IS NOT NULL)
 THEN RAISE EXCEPTION 'Importación de cinco integrantes o fecha de ingreso incorrectas'; END IF;
 row_data:=jsonb_build_object('tipo_documento',tipo_nombre,'documento','importado-a',
    'recaudo_id',recaudo,'fecha_recepcion','2020-01-05',
    'precision_recepcion','EXACT','recepcion_original','2020-01-05T12:00:00-05:00',
    'monto','150','medio_id',medio,'sin_cupo',false);
 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data),
    jsonb_build_object('numero',3,'datos',row_data||
      jsonb_build_object('documento','importado-b','sin_cupo',false)));
 lot:=acceso.previsualizar_lote_importacion(token,'abonos','sin-excepcion.xlsx',
   'sha-sin-excepcion',payload,18);
 IF (lot->>'errores')::int=0 THEN
   RAISE EXCEPTION 'La vista previa no detectó conflicto por último cupo';
 END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Se confirmó un lote que agotaba cupos sin excepción';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
 IF EXISTS(SELECT 1 FROM iglesia.movimiento WHERE lote_id=(lot->>'id')::bigint) THEN
   RAISE EXCEPTION 'Falló el rollback atómico tras el segundo abono'; END IF;

 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data),
   jsonb_build_object('numero',3,'datos',row_data||
     jsonb_build_object('documento','importado-b','sin_cupo',true,
       'justificacion','Dinero recibido sin poder asegurar asiento')));
 lot:=acceso.previsualizar_lote_importacion(token,'abonos','abonos.xlsx',
   'sha-abonos-validos',payload,18);
 IF (lot->>'errores')::int<>0 THEN RAISE EXCEPTION 'Abonos válidos rechazados: %',lot; END IF;
 confirmed:=acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,
   jsonb_build_object('3','Se revisó comprobante del dinero recibido excepcionalmente sin cupo'),
   18,'America/Bogota');
 batch:=(lot->>'id')::bigint;
 IF confirmed->>'estado'<>'confirmado' OR (confirmed->>'cupos_asignados')::int<>1
    OR (SELECT count(*) FROM iglesia.movimiento WHERE lote_id=batch AND origen='excel')<>2
    OR (SELECT cupo FROM iglesia.inscripcion WHERE id=ia)<>'asegurado'
    OR (SELECT cupo FROM iglesia.inscripcion WHERE id=ib)<>'sin_asegurar'
    OR (SELECT abonado FROM iglesia.saldo_participante WHERE id=ppa)<>150 THEN
    RAISE EXCEPTION 'Cupo o contabilidad de lote incorrectos: %, saldo A %, saldo B %, cupo A %, cupo B %, politica %, movimientos %',
       confirmed,
       (SELECT abonado FROM iglesia.saldo_participante WHERE id=ppa),
       (SELECT abonado FROM iglesia.saldo_participante WHERE id=ppb),
       (SELECT cupo FROM iglesia.inscripcion WHERE id=ia),
       (SELECT cupo FROM iglesia.inscripcion WHERE id=ib),
       (SELECT modalidad||':'||coalesce(minimo::text,'NULL') FROM iglesia.politica_reserva WHERE id=policy),
       (SELECT jsonb_agg(jsonb_build_object('participante',participante_id,'precision',precision_recepcion,'monto',monto)) FROM iglesia.movimiento WHERE lote_id=batch);
 END IF;
 IF (SELECT count(*) FROM iglesia.lote_fila WHERE lote_id=batch)<>2 THEN
    RAISE EXCEPTION 'Faltan vínculos de filas del lote'; END IF;
 -- Coincidencia exacta persona/fecha/valor: exige revisión explícita.
 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data));
 lot:=acceso.previsualizar_lote_importacion(token,'abonos','duplicado-revisable.xlsx',
    'sha-duplicado-revisable',payload,18);
 IF (lot->>'advertencias')::int=0 THEN RAISE EXCEPTION 'Duplicado no advertido'; END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Se confirmó advertencia sin revisión';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
 confirmed:=acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,
   jsonb_build_object('2','Comprobante revisado: registro independiente'),18,'America/Bogota');
 IF confirmed->>'estado'<>'confirmado' THEN
   RAISE EXCEPTION 'No se confirmó duplicado revisado'; END IF;
 IF (SELECT count(*) FROM iglesia.movimiento WHERE lote_id=(lot->>'id')::bigint AND origen='excel')<>1 THEN
   RAISE EXCEPTION 'Duplicado aceptado no asociado a su lote'; END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,batch,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Se confirmó dos veces un mismo lote';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
END $$;
ROLLBACK;
 AND i.ingreso IS NULL)<>5 THEN
   RAISE EXCEPTION 'No se importaron los cinco integrantes con fecha opcional vacía y ceros iniciales';
 END IF;
 IF NOT EXISTS(
    SELECT 1 FROM iglesia.persona p JOIN iglesia.integrante_ministerio im ON im.integrante_id=p.id
    WHERE p.documento='00000001' AND im.ministerio_id=ministerio_prueba
 ) OR NOT EXISTS(
    SELECT 1 FROM iglesia.persona p JOIN iglesia.integrante_ministerio im ON im.integrante_id=p.id
    WHERE p.documento='00000001' AND im.ministerio_id=segundo_ministerio
 ) THEN RAISE EXCEPTION 'No se guardaron las relaciones con ambos ministerios'; END IF;
 IF (SELECT count(*) FROM acceso.listar_integrantes(
      token,'{}'::jsonb,NULL,0,'America/Bogota',false)
      WHERE documento ~ '^0000000[1-5]
 -- Un lote mixto no puede persistir parcialmente.
 row_data:=jsonb_build_object('tipo_documento',tipo_nombre,'documento','00000100',
   'nombres','Válida','apellidos','Prueba','nacimiento','1991-01-01',
   'genero','NR','medio','presencial','aceptacion','SI','ministerios','','ingreso','');
 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data),
   jsonb_build_object('numero',3,'datos',row_data||jsonb_build_object('documento','00000001')));
 lot:=acceso.previsualizar_lote_importacion(token,'integrantes','mixto.xlsx',
   'sha-mixto-atomico',payload,18);
 IF (lot->>'errores')::int=0 THEN RAISE EXCEPTION 'No detectó el duplicado dentro del lote mixto'; END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Confirmó incorrectamente un lote mixto';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
 IF EXISTS (SELECT 1 FROM iglesia.persona WHERE documento='00000100') THEN
   RAISE EXCEPTION 'El lote mixto persistió parcialmente';
 END IF;

 -- RN-051: dos participantes compiten por el único cupo disponible.
 row_data:=jsonb_build_object('tipo_documento',tipo_nombre,'documento','importado-a',
    'recaudo_id',recaudo,'fecha_recepcion','2020-01-05',
    'precision_recepcion','EXACT','recepcion_original','2020-01-05T12:00:00-05:00',
    'monto','150','medio_id',medio,'sin_cupo',false);
 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data),
    jsonb_build_object('numero',3,'datos',row_data||
      jsonb_build_object('documento','importado-b','sin_cupo',false)));
 lot:=acceso.previsualizar_lote_importacion(token,'abonos','sin-excepcion.xlsx',
   'sha-sin-excepcion',payload,18);
 IF (lot->>'errores')::int=0 THEN
   RAISE EXCEPTION 'La vista previa no detectó conflicto por último cupo';
 END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Se confirmó un lote que agotaba cupos sin excepción';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
 IF EXISTS(SELECT 1 FROM iglesia.movimiento WHERE lote_id=(lot->>'id')::bigint) THEN
   RAISE EXCEPTION 'Falló el rollback atómico tras el segundo abono'; END IF;

 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data),
   jsonb_build_object('numero',3,'datos',row_data||
     jsonb_build_object('documento','importado-b','sin_cupo',true,
       'justificacion','Dinero recibido sin poder asegurar asiento')));
 lot:=acceso.previsualizar_lote_importacion(token,'abonos','abonos.xlsx',
   'sha-abonos-validos',payload,18);
 IF (lot->>'errores')::int<>0 THEN RAISE EXCEPTION 'Abonos válidos rechazados: %',lot; END IF;
 confirmed:=acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,
   jsonb_build_object('3','Se revisó comprobante del dinero recibido excepcionalmente sin cupo'),
   18,'America/Bogota');
 batch:=(lot->>'id')::bigint;
 IF confirmed->>'estado'<>'confirmado' OR (confirmed->>'cupos_asignados')::int<>1
    OR (SELECT count(*) FROM iglesia.movimiento WHERE lote_id=batch AND origen='excel')<>2
    OR (SELECT cupo FROM iglesia.inscripcion WHERE id=ia)<>'asegurado'
    OR (SELECT cupo FROM iglesia.inscripcion WHERE id=ib)<>'sin_asegurar'
    OR (SELECT abonado FROM iglesia.saldo_participante WHERE id=ppa)<>150 THEN
    RAISE EXCEPTION 'Cupo o contabilidad de lote incorrectos: %, saldo A %, saldo B %, cupo A %, cupo B %, politica %, movimientos %',
       confirmed,
       (SELECT abonado FROM iglesia.saldo_participante WHERE id=ppa),
       (SELECT abonado FROM iglesia.saldo_participante WHERE id=ppb),
       (SELECT cupo FROM iglesia.inscripcion WHERE id=ia),
       (SELECT cupo FROM iglesia.inscripcion WHERE id=ib),
       (SELECT modalidad||':'||coalesce(minimo::text,'NULL') FROM iglesia.politica_reserva WHERE id=policy),
       (SELECT jsonb_agg(jsonb_build_object('participante',participante_id,'precision',precision_recepcion,'monto',monto)) FROM iglesia.movimiento WHERE lote_id=batch);
 END IF;
 IF (SELECT count(*) FROM iglesia.lote_fila WHERE lote_id=batch)<>2 THEN
    RAISE EXCEPTION 'Faltan vínculos de filas del lote'; END IF;
 -- Coincidencia exacta persona/fecha/valor: exige revisión explícita.
 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data));
 lot:=acceso.previsualizar_lote_importacion(token,'abonos','duplicado-revisable.xlsx',
    'sha-duplicado-revisable',payload,18);
 IF (lot->>'advertencias')::int=0 THEN RAISE EXCEPTION 'Duplicado no advertido'; END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Se confirmó advertencia sin revisión';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
 confirmed:=acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,
   jsonb_build_object('2','Comprobante revisado: registro independiente'),18,'America/Bogota');
 IF confirmed->>'estado'<>'confirmado' THEN
   RAISE EXCEPTION 'No se confirmó duplicado revisado'; END IF;
 IF (SELECT count(*) FROM iglesia.movimiento WHERE lote_id=(lot->>'id')::bigint AND origen='excel')<>1 THEN
   RAISE EXCEPTION 'Duplicado aceptado no asociado a su lote'; END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,batch,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Se confirmó dos veces un mismo lote';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
END $$;
ROLLBACK;
)<>5 THEN
   RAISE EXCEPTION 'El listado no devolvió cinco integrantes importados';
 END IF;
 IF EXISTS (SELECT 1 FROM acceso.listar_integrantes(
      token,'{}'::jsonb,NULL,0,'America/Bogota',false)
      WHERE documento ~ '^0000000[1-5]
 -- Un lote mixto no puede persistir parcialmente.
 row_data:=jsonb_build_object('tipo_documento',tipo_nombre,'documento','00000100',
   'nombres','Válida','apellidos','Prueba','nacimiento','1991-01-01',
   'genero','NR','medio','presencial','aceptacion','SI','ministerios','','ingreso','');
 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data),
   jsonb_build_object('numero',3,'datos',row_data||jsonb_build_object('documento','00000001')));
 lot:=acceso.previsualizar_lote_importacion(token,'integrantes','mixto.xlsx',
   'sha-mixto-atomico',payload,18);
 IF (lot->>'errores')::int=0 THEN RAISE EXCEPTION 'No detectó el duplicado dentro del lote mixto'; END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Confirmó incorrectamente un lote mixto';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
 IF EXISTS (SELECT 1 FROM iglesia.persona WHERE documento='00000100') THEN
   RAISE EXCEPTION 'El lote mixto persistió parcialmente';
 END IF;

 -- RN-051: dos participantes compiten por el único cupo disponible.
 row_data:=jsonb_build_object('tipo_documento',tipo_nombre,'documento','importado-a',
    'recaudo_id',recaudo,'fecha_recepcion','2020-01-05',
    'precision_recepcion','EXACT','recepcion_original','2020-01-05T12:00:00-05:00',
    'monto','150','medio_id',medio,'sin_cupo',false);
 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data),
    jsonb_build_object('numero',3,'datos',row_data||
      jsonb_build_object('documento','importado-b','sin_cupo',false)));
 lot:=acceso.previsualizar_lote_importacion(token,'abonos','sin-excepcion.xlsx',
   'sha-sin-excepcion',payload,18);
 IF (lot->>'errores')::int=0 THEN
   RAISE EXCEPTION 'La vista previa no detectó conflicto por último cupo';
 END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Se confirmó un lote que agotaba cupos sin excepción';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
 IF EXISTS(SELECT 1 FROM iglesia.movimiento WHERE lote_id=(lot->>'id')::bigint) THEN
   RAISE EXCEPTION 'Falló el rollback atómico tras el segundo abono'; END IF;

 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data),
   jsonb_build_object('numero',3,'datos',row_data||
     jsonb_build_object('documento','importado-b','sin_cupo',true,
       'justificacion','Dinero recibido sin poder asegurar asiento')));
 lot:=acceso.previsualizar_lote_importacion(token,'abonos','abonos.xlsx',
   'sha-abonos-validos',payload,18);
 IF (lot->>'errores')::int<>0 THEN RAISE EXCEPTION 'Abonos válidos rechazados: %',lot; END IF;
 confirmed:=acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,
   jsonb_build_object('3','Se revisó comprobante del dinero recibido excepcionalmente sin cupo'),
   18,'America/Bogota');
 batch:=(lot->>'id')::bigint;
 IF confirmed->>'estado'<>'confirmado' OR (confirmed->>'cupos_asignados')::int<>1
    OR (SELECT count(*) FROM iglesia.movimiento WHERE lote_id=batch AND origen='excel')<>2
    OR (SELECT cupo FROM iglesia.inscripcion WHERE id=ia)<>'asegurado'
    OR (SELECT cupo FROM iglesia.inscripcion WHERE id=ib)<>'sin_asegurar'
    OR (SELECT abonado FROM iglesia.saldo_participante WHERE id=ppa)<>150 THEN
    RAISE EXCEPTION 'Cupo o contabilidad de lote incorrectos: %, saldo A %, saldo B %, cupo A %, cupo B %, politica %, movimientos %',
       confirmed,
       (SELECT abonado FROM iglesia.saldo_participante WHERE id=ppa),
       (SELECT abonado FROM iglesia.saldo_participante WHERE id=ppb),
       (SELECT cupo FROM iglesia.inscripcion WHERE id=ia),
       (SELECT cupo FROM iglesia.inscripcion WHERE id=ib),
       (SELECT modalidad||':'||coalesce(minimo::text,'NULL') FROM iglesia.politica_reserva WHERE id=policy),
       (SELECT jsonb_agg(jsonb_build_object('participante',participante_id,'precision',precision_recepcion,'monto',monto)) FROM iglesia.movimiento WHERE lote_id=batch);
 END IF;
 IF (SELECT count(*) FROM iglesia.lote_fila WHERE lote_id=batch)<>2 THEN
    RAISE EXCEPTION 'Faltan vínculos de filas del lote'; END IF;
 -- Coincidencia exacta persona/fecha/valor: exige revisión explícita.
 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data));
 lot:=acceso.previsualizar_lote_importacion(token,'abonos','duplicado-revisable.xlsx',
    'sha-duplicado-revisable',payload,18);
 IF (lot->>'advertencias')::int=0 THEN RAISE EXCEPTION 'Duplicado no advertido'; END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Se confirmó advertencia sin revisión';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
 confirmed:=acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,
   jsonb_build_object('2','Comprobante revisado: registro independiente'),18,'America/Bogota');
 IF confirmed->>'estado'<>'confirmado' THEN
   RAISE EXCEPTION 'No se confirmó duplicado revisado'; END IF;
 IF (SELECT count(*) FROM iglesia.movimiento WHERE lote_id=(lot->>'id')::bigint AND origen='excel')<>1 THEN
   RAISE EXCEPTION 'Duplicado aceptado no asociado a su lote'; END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,batch,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Se confirmó dos veces un mismo lote';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
END $$;
ROLLBACK;

        AND (telefono IS NOT NULL OR correo IS NOT NULL OR ingreso IS NOT NULL)) THEN
   RAISE EXCEPTION 'Los campos opcionales del lote no quedaron en NULL';
 END IF;

 -- Un lote mixto no puede persistir parcialmente.
 row_data:=jsonb_build_object('tipo_documento',tipo_nombre,'documento','00000100',
   'nombres','Válida','apellidos','Prueba','nacimiento','1991-01-01',
   'genero','NR','medio','presencial','aceptacion','SI','ministerios','','ingreso','');
 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data),
   jsonb_build_object('numero',3,'datos',row_data||jsonb_build_object('documento','00000001')));
 lot:=acceso.previsualizar_lote_importacion(token,'integrantes','mixto.xlsx',
   'sha-mixto-atomico',payload,18);
 IF (lot->>'errores')::int=0 THEN RAISE EXCEPTION 'No detectó el duplicado dentro del lote mixto'; END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Confirmó incorrectamente un lote mixto';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
 IF EXISTS (SELECT 1 FROM iglesia.persona WHERE documento='00000100') THEN
   RAISE EXCEPTION 'El lote mixto persistió parcialmente';
 END IF;

 -- RN-051: dos participantes compiten por el único cupo disponible.
 row_data:=jsonb_build_object('tipo_documento',tipo_nombre,'documento','importado-a',
    'recaudo_id',recaudo,'fecha_recepcion','2020-01-05',
    'precision_recepcion','EXACT','recepcion_original','2020-01-05T12:00:00-05:00',
    'monto','150','medio_id',medio,'sin_cupo',false);
 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data),
    jsonb_build_object('numero',3,'datos',row_data||
      jsonb_build_object('documento','importado-b','sin_cupo',false)));
 lot:=acceso.previsualizar_lote_importacion(token,'abonos','sin-excepcion.xlsx',
   'sha-sin-excepcion',payload,18);
 IF (lot->>'errores')::int=0 THEN
   RAISE EXCEPTION 'La vista previa no detectó conflicto por último cupo';
 END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Se confirmó un lote que agotaba cupos sin excepción';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
 IF EXISTS(SELECT 1 FROM iglesia.movimiento WHERE lote_id=(lot->>'id')::bigint) THEN
   RAISE EXCEPTION 'Falló el rollback atómico tras el segundo abono'; END IF;

 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data),
   jsonb_build_object('numero',3,'datos',row_data||
     jsonb_build_object('documento','importado-b','sin_cupo',true,
       'justificacion','Dinero recibido sin poder asegurar asiento')));
 lot:=acceso.previsualizar_lote_importacion(token,'abonos','abonos.xlsx',
   'sha-abonos-validos',payload,18);
 IF (lot->>'errores')::int<>0 THEN RAISE EXCEPTION 'Abonos válidos rechazados: %',lot; END IF;
 confirmed:=acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,
   jsonb_build_object('3','Se revisó comprobante del dinero recibido excepcionalmente sin cupo'),
   18,'America/Bogota');
 batch:=(lot->>'id')::bigint;
 IF confirmed->>'estado'<>'confirmado' OR (confirmed->>'cupos_asignados')::int<>1
    OR (SELECT count(*) FROM iglesia.movimiento WHERE lote_id=batch AND origen='excel')<>2
    OR (SELECT cupo FROM iglesia.inscripcion WHERE id=ia)<>'asegurado'
    OR (SELECT cupo FROM iglesia.inscripcion WHERE id=ib)<>'sin_asegurar'
    OR (SELECT abonado FROM iglesia.saldo_participante WHERE id=ppa)<>150 THEN
    RAISE EXCEPTION 'Cupo o contabilidad de lote incorrectos: %, saldo A %, saldo B %, cupo A %, cupo B %, politica %, movimientos %',
       confirmed,
       (SELECT abonado FROM iglesia.saldo_participante WHERE id=ppa),
       (SELECT abonado FROM iglesia.saldo_participante WHERE id=ppb),
       (SELECT cupo FROM iglesia.inscripcion WHERE id=ia),
       (SELECT cupo FROM iglesia.inscripcion WHERE id=ib),
       (SELECT modalidad||':'||coalesce(minimo::text,'NULL') FROM iglesia.politica_reserva WHERE id=policy),
       (SELECT jsonb_agg(jsonb_build_object('participante',participante_id,'precision',precision_recepcion,'monto',monto)) FROM iglesia.movimiento WHERE lote_id=batch);
 END IF;
 IF (SELECT count(*) FROM iglesia.lote_fila WHERE lote_id=batch)<>2 THEN
    RAISE EXCEPTION 'Faltan vínculos de filas del lote'; END IF;
 -- Coincidencia exacta persona/fecha/valor: exige revisión explícita.
 payload:=jsonb_build_array(jsonb_build_object('numero',2,'datos',row_data));
 lot:=acceso.previsualizar_lote_importacion(token,'abonos','duplicado-revisable.xlsx',
    'sha-duplicado-revisable',payload,18);
 IF (lot->>'advertencias')::int=0 THEN RAISE EXCEPTION 'Duplicado no advertido'; END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Se confirmó advertencia sin revisión';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
 confirmed:=acceso.confirmar_lote_importacion(token,(lot->>'id')::bigint,
   jsonb_build_object('2','Comprobante revisado: registro independiente'),18,'America/Bogota');
 IF confirmed->>'estado'<>'confirmado' THEN
   RAISE EXCEPTION 'No se confirmó duplicado revisado'; END IF;
 IF (SELECT count(*) FROM iglesia.movimiento WHERE lote_id=(lot->>'id')::bigint AND origen='excel')<>1 THEN
   RAISE EXCEPTION 'Duplicado aceptado no asociado a su lote'; END IF;
 BEGIN
   PERFORM acceso.confirmar_lote_importacion(token,batch,'{}'::jsonb,18,'America/Bogota');
   RAISE EXCEPTION 'Se confirmó dos veces un mismo lote';
 EXCEPTION WHEN sqlstate '22023' THEN NULL;
 END;
END $$;
ROLLBACK;
