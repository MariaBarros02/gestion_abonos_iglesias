BEGIN;
DO $$
DECLARE
  doc bigint; pastor_person bigint; pastor bigint; token text := 'prueba-detalle-evento-pagos';
  person_id bigint; category_id bigint; method_id bigint;
  fixed_fund bigint; variable_fund bigint; stage_fund bigint;
  fixed_event bigint; variable_event bigint; stage_event bigint;
  policy_id bigint; enrollment_id bigint; participant_id bigint;
  fixed_zero bigint; fixed_partial bigint; fixed_paid bigint; variable_part bigint; stage_part bigint;
  idx integer; result jsonb; items jsonb; item jsonb;
BEGIN
  INSERT INTO iglesia.tipo_documento(nombre) VALUES('Documento detalle pagos') RETURNING id INTO doc;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
  VALUES(doc,'pastoral-detalle-pagos','Pastoral','Detalle','1980-01-01','NR') RETURNING id INTO pastor_person;
  INSERT INTO iglesia.usuario(persona_id,correo,hash_clave,rol,estado)
  VALUES(pastor_person,'pastoral-detalle-pagos@example.test','hash-solo-prueba','pastoral','activo') RETURNING id INTO pastor;
  INSERT INTO iglesia.sesion(usuario_id,hash_token,vence)
  VALUES(pastor,token,clock_timestamp()+interval '20 minutes');
  INSERT INTO iglesia.categoria(nombre) VALUES('Detalle de pagos') RETURNING id INTO category_id;
  INSERT INTO iglesia.medio_pago(nombre) VALUES('Detalle pagos medio') RETURNING id INTO method_id;
  INSERT INTO iglesia.recaudo(nombre,categoria_id,modalidad,precio,estado)
  VALUES('Evento fijo de prueba',category_id,'fijo',150000,'activo') RETURNING id INTO fixed_fund;
  INSERT INTO iglesia.recaudo(nombre,categoria_id,modalidad,estado)
  VALUES('Evento variable de prueba',category_id,'variable','activo') RETURNING id INTO variable_fund;
  INSERT INTO iglesia.recaudo(nombre,categoria_id,modalidad,estado)
  VALUES('Evento escalonado de prueba',category_id,'escalonado','activo') RETURNING id INTO stage_fund;

  FOR idx IN 1..3 LOOP
    INSERT INTO iglesia.evento(nombre,recaudo_id,inicio,fin,inscripcion_inicio,inscripcion_fin,estado)
    VALUES('Detalle de pagos '||idx,CASE idx WHEN 1 THEN fixed_fund WHEN 2 THEN variable_fund ELSE stage_fund END,
      clock_timestamp()+interval '2 days',clock_timestamp()+interval '4 days',
      clock_timestamp()-interval '2 days',clock_timestamp()+interval '1 day','activo')
    RETURNING id INTO fixed_event;
    INSERT INTO iglesia.politica_reserva(evento_id,modalidad)
    VALUES(fixed_event,'inmediata') RETURNING id INTO policy_id;
    IF idx=1 THEN fixed_event:=fixed_event;
    ELSIF idx=2 THEN variable_event:=fixed_event;
    ELSE stage_event:=fixed_event; END IF;
  END LOOP;
  -- Buscar el evento fijo por su recaudo tras el ciclo.
  SELECT id INTO fixed_event FROM iglesia.evento WHERE recaudo_id=fixed_fund;

  FOR idx IN 1..5 LOOP
    INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(doc,'integrante-detalle-'||idx,'Integrante '||idx,'Pago','1990-01-01','NR') RETURNING id INTO person_id;
    INSERT INTO iglesia.integrante(id,estado) VALUES(person_id,'activo');
    INSERT INTO iglesia.inscripcion(evento_id,integrante_id,politica_id,estado,cupo,confirmada)
    SELECT e.id,person_id,p.id,'activa','asegurado',clock_timestamp()
    FROM iglesia.evento e JOIN iglesia.politica_reserva p ON p.evento_id=e.id
    WHERE e.id=CASE WHEN idx<=3 THEN fixed_event WHEN idx=4 THEN variable_event ELSE stage_event END
    RETURNING id INTO enrollment_id;
    INSERT INTO iglesia.participante(recaudo_id,integrante_id,inscripcion_id,estado,compromiso)
    VALUES(CASE WHEN idx<=3 THEN fixed_fund WHEN idx=4 THEN variable_fund ELSE stage_fund END,
      person_id,enrollment_id,'activo',
      CASE WHEN idx=4 THEN 200000 ELSE NULL END)
    RETURNING id INTO participant_id;
    IF idx=1 THEN fixed_zero:=enrollment_id;
    ELSIF idx=2 THEN fixed_partial:=enrollment_id;
    ELSIF idx=3 THEN fixed_paid:=enrollment_id;
    ELSIF idx=4 THEN variable_part:=enrollment_id;
    ELSE stage_part:=enrollment_id; END IF;
    IF idx IN (2,3) THEN
      INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,anonimo,
        registrador_id,medio_id,tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
      VALUES(fixed_fund,participant_id,person_id,true,pastor,method_id,'abono',
        CASE idx WHEN 2 THEN 50000 ELSE 150000 END,'COP',
        clock_timestamp()-interval '1 hour',clock_timestamp()-interval '1 hour',gen_random_uuid(),'manual');
    END IF;
  END LOOP;

  result:=acceso.detalle_evento(token,fixed_event);
  IF result IS NULL OR jsonb_array_length(result->'inscripciones')<>3 THEN
    RAISE EXCEPTION 'Detalle fijo sin todas las inscripciones: %',result; END IF;
  SELECT x INTO item FROM jsonb_array_elements(result->'inscripciones') x
    WHERE (x->>'id')::bigint=fixed_zero;
  IF (item->>'abonado')::numeric<>0 OR (item->>'compromiso')::numeric<>150000
     OR (item->>'pendiente')::numeric<>150000 THEN
    RAISE EXCEPTION 'No pagado fijo: %',item; END IF;
  SELECT x INTO item FROM jsonb_array_elements(result->'inscripciones') x
    WHERE (x->>'id')::bigint=fixed_partial;
  IF (item->>'abonado')::numeric<>50000 OR (item->>'compromiso')::numeric<>150000
     OR (item->>'pendiente')::numeric<>100000 THEN
    RAISE EXCEPTION 'Pago parcial fijo: %',item; END IF;
  SELECT x INTO item FROM jsonb_array_elements(result->'inscripciones') x
    WHERE (x->>'id')::bigint=fixed_paid;
  IF (item->>'abonado')::numeric<>150000 OR (item->>'compromiso')::numeric<>150000
     OR (item->>'pendiente')::numeric<>0 THEN
    RAISE EXCEPTION 'Pago completo fijo: %',item; END IF;

  result:=acceso.detalle_evento(token,variable_event);
  SELECT x INTO item FROM jsonb_array_elements(result->'inscripciones') x
    WHERE (x->>'id')::bigint=variable_part;
  IF (item->>'compromiso')::numeric<>200000 OR (item->>'abonado')::numeric<>0
     OR (item->>'pendiente')::numeric<>200000 THEN
    RAISE EXCEPTION 'Modalidad variable: %',item; END IF;
  result:=acceso.detalle_evento(token,stage_event);
  SELECT x INTO item FROM jsonb_array_elements(result->'inscripciones') x
    WHERE (x->>'id')::bigint=stage_part;
  IF item->>'compromiso'<>'null' AND item->'compromiso'<>'null'::jsonb THEN
    RAISE EXCEPTION 'Precio escalonado sin adquirir fue inventado: %',item; END IF;
END $$;
ROLLBACK;
