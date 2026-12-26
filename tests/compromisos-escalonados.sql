-- Ejecutar contra una base de pruebas con migraciones 044-048 aplicadas.
-- Todo se revierte: no modifica los datos existentes.
BEGIN;
DO $$
DECLARE
  td bigint; pastorpersona bigint; pastor bigint; cat bigint; medio bigint;
  fund bigint; lowerfund bigint; etapa bigint; person_id bigint;
  paid bigint; partial bigint; empty_id bigint; reduced bigint; j integer;
  evento bigint; politica bigint; inscrito bigint; movimiento_origen bigint;
  ahora timestamptz := statement_timestamp();
  balance record; changed integer;
BEGIN
  INSERT INTO iglesia.tipo_documento(nombre) VALUES ('Documento test escalonado')
  RETURNING id INTO td;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
  VALUES(td,'test-etapas-pastor','Pastoral','Prueba','1980-01-01','NR')
  RETURNING id INTO pastorpersona;
  INSERT INTO iglesia.usuario(persona_id,correo,hash_clave,rol,estado)
  VALUES(pastorpersona,'etapas-test@example.test','hash-prueba','pastoral','activo')
  RETURNING id INTO pastor;
  INSERT INTO iglesia.categoria(nombre) VALUES ('Categoría prueba etapas') RETURNING id INTO cat;
  INSERT INTO iglesia.medio_pago(nombre) VALUES ('Pago prueba etapas') RETURNING id INTO medio;
  INSERT INTO iglesia.recaudo(nombre,categoria_id,modalidad,estado)
  VALUES ('Escalonado test',cat,'escalonado','activo') RETURNING id INTO fund;
  INSERT INTO iglesia.etapa(recaudo_id,nombre) VALUES(fund,'Preventa') RETURNING id INTO etapa;
  INSERT INTO iglesia.etapa_version(etapa_id,recaudo_id,periodo,version_vigencia,precio,autor_id)
  VALUES(etapa,fund,tstzrange(ahora-interval '5 days',ahora-interval '1 day','[)'),
     tstzrange(ahora-interval '1 hour',NULL,'[)'),80000,pastor);
  INSERT INTO iglesia.etapa(recaudo_id,nombre) VALUES(fund,'Primera etapa') RETURNING id INTO etapa;
  INSERT INTO iglesia.etapa_version(etapa_id,recaudo_id,periodo,version_vigencia,precio,autor_id)
  VALUES(etapa,fund,tstzrange(ahora-interval '1 day',ahora+interval '1 day','[)'),
     tstzrange(ahora-interval '1 hour',NULL,'[)'),100000,pastor);
  INSERT INTO iglesia.etapa(recaudo_id,nombre) VALUES(fund,'Última etapa') RETURNING id INTO etapa;
  INSERT INTO iglesia.etapa_version(etapa_id,recaudo_id,periodo,version_vigencia,precio,autor_id)
  VALUES(etapa,fund,tstzrange(ahora+interval '1 day',ahora+interval '5 days','[)'),
     tstzrange(ahora-interval '1 hour',NULL,'[)'),120000,pastor);

  IF iglesia.precio_escalonado_en(fund,ahora-interval '2 days')<>80000
    OR iglesia.precio_escalonado_en(fund,ahora)<>100000
    OR iglesia.precio_escalonado_en(fund,ahora+interval '2 days')<>120000
    OR iglesia.precio_escalonado_en(fund,ahora+interval '7 days')<>120000
  THEN RAISE EXCEPTION 'Fallo selección escalonada/última etapa'; END IF;

  FOR j IN 1..3 LOOP
    INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(td,'test-etapas-'||j,'Integrante '||j,'Prueba','1990-01-01','NR')
    RETURNING id INTO person_id;
    INSERT INTO iglesia.integrante(id,estado) VALUES(person_id,'activo');
    INSERT INTO iglesia.participante(recaudo_id,integrante_id,estado)
    VALUES(fund,person_id,'activo') RETURNING id INTO paid;
    IF j=1 THEN
      empty_id:=paid;
    ELSIF j=2 THEN
      partial:=paid;
      INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,anonimo,
        registrador_id,medio_id,tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
      VALUES(fund,paid,person_id,true,pastor,medio,'abono',30000,'COP',
        ahora-interval '2 days',ahora-interval '2 days',gen_random_uuid(),'manual');
    ELSE
      INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,anonimo,
        registrador_id,medio_id,tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
      VALUES(fund,paid,person_id,true,pastor,medio,'abono',80000,'COP',
        ahora-interval '2 days',ahora-interval '2 days',gen_random_uuid(),'manual');
    END IF;
  END LOOP;
  SELECT * INTO balance FROM iglesia.saldo_participante WHERE id=empty_id;
  IF balance.compromiso<>100000 OR balance.pendiente<>100000 THEN
    RAISE EXCEPTION 'Sin abono: compromiso no actualizado: %',to_jsonb(balance); END IF;
  SELECT * INTO balance FROM iglesia.saldo_participante WHERE id=partial;
  IF balance.compromiso<>100000 OR balance.abonado<>30000 OR balance.pendiente<>70000
     OR balance.precio_adquirido IS NOT NULL THEN
    RAISE EXCEPTION 'Abono parcial no conservado: %',to_jsonb(balance); END IF;
  SELECT * INTO balance FROM iglesia.saldo_participante WHERE id=paid;
  IF balance.compromiso<>80000 OR balance.pendiente<>0 OR balance.precio_adquirido<>80000 THEN
    RAISE EXCEPTION 'Precio previamente adquirido cambió: %',to_jsonb(balance); END IF;

  -- Un cupo asegurado NO congela el precio si todavía hay deuda.
  INSERT INTO iglesia.evento(recaudo_id,nombre,inicio,fin,inscripcion_inicio,
    inscripcion_fin,estado,capacidad)
  VALUES(fund,'Evento escalonado de prueba',ahora+interval '10 days',
    ahora+interval '20 days',ahora-interval '1 day',
    ahora+interval '5 days','activo',25) RETURNING id INTO evento;
  INSERT INTO iglesia.politica_reserva(evento_id,modalidad)
  VALUES(evento,'inmediata') RETURNING id INTO politica;
  INSERT INTO iglesia.inscripcion(evento_id,integrante_id,politica_id,estado,
    cupo,confirmada)
  SELECT evento,p.integrante_id,politica,'activa','asegurado',ahora
  FROM iglesia.participante p WHERE p.id=partial RETURNING id INTO inscrito;
  UPDATE iglesia.participante SET inscripcion_id=inscrito WHERE id=partial;
  SELECT * INTO balance FROM iglesia.saldo_participante WHERE id=partial;
  IF balance.compromiso<>100000 OR balance.pendiente<>70000 THEN
    RAISE EXCEPTION 'Cupo asegurado congeló indebidamente un precio parcial'; END IF;

  -- La devolución que rompe cobertura debe descongelar el precio previo.
  SELECT id INTO movimiento_origen FROM iglesia.movimiento
  WHERE participante_id=paid AND tipo='abono' ORDER BY id DESC LIMIT 1;
  INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,anonimo,
    registrador_id,medio_id,tipo,monto,moneda,recepcion_original,efectivo,
    correlacion,origen,origen_id,motivo)
  SELECT fund,paid,p.integrante_id,true,pastor,medio,'devolucion',20000,'COP',
    ahora,ahora,gen_random_uuid(),'manual',movimiento_origen,'Prueba de devolución'
  FROM iglesia.participante p WHERE p.id=paid;
  SELECT * INTO balance FROM iglesia.saldo_participante WHERE id=paid;
  IF balance.precio_adquirido IS NOT NULL OR balance.compromiso<>100000
      OR balance.abonado<>60000 OR balance.pendiente<>40000 THEN
    RAISE EXCEPTION 'Devolución no reevalúa precio: %',to_jsonb(balance); END IF;

  -- Reducción de etapa sin nuevo abono: conciliación registra precio adquirido.
  INSERT INTO iglesia.recaudo(nombre,categoria_id,modalidad,estado)
  VALUES ('Reducción test',cat,'escalonado','activo') RETURNING id INTO lowerfund;
  INSERT INTO iglesia.etapa(recaudo_id,nombre) VALUES(lowerfund,'Antes de reducción') RETURNING id INTO etapa;
  INSERT INTO iglesia.etapa_version(etapa_id,recaudo_id,periodo,version_vigencia,precio,autor_id)
  VALUES(etapa,lowerfund,tstzrange(ahora-interval '5 days',ahora-interval '1 day','[)'),
     tstzrange(ahora-interval '1 hour',NULL,'[)'),100000,pastor);
  INSERT INTO iglesia.etapa(recaudo_id,nombre) VALUES(lowerfund,'Reducción') RETURNING id INTO etapa;
  INSERT INTO iglesia.etapa_version(etapa_id,recaudo_id,periodo,version_vigencia,precio,autor_id)
  VALUES(etapa,lowerfund,tstzrange(ahora-interval '1 day',ahora+interval '5 days','[)'),
     tstzrange(ahora-interval '1 hour',NULL,'[)'),70000,pastor);
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
  VALUES(td,'test-etapas-reduccion','Reducción','Prueba','1990-01-01','NR')
  RETURNING id INTO person_id;
  INSERT INTO iglesia.integrante(id,estado) VALUES(person_id,'activo');
  INSERT INTO iglesia.participante(recaudo_id,integrante_id,estado)
  VALUES(lowerfund,person_id,'activo') RETURNING id INTO reduced;
  INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,anonimo,
    registrador_id,medio_id,tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
  VALUES(lowerfund,reduced,person_id,true,pastor,medio,'abono',80000,'COP',
    ahora-interval '2 days',ahora-interval '2 days',gen_random_uuid(),'manual');
  SELECT iglesia.conciliar_adquisiciones_escalonadas() INTO changed;
  SELECT * INTO balance FROM iglesia.saldo_participante WHERE id=reduced;
  IF balance.precio_adquirido<>70000 OR balance.compromiso<>70000 OR balance.excedente<>10000 THEN
    RAISE EXCEPTION 'Reducción sin nuevo abono: %',to_jsonb(balance); END IF;
  SELECT iglesia.conciliar_adquisiciones_escalonadas() INTO changed;
  IF changed<>0 THEN RAISE EXCEPTION 'Conciliación no idempotente: %',changed; END IF;
END $$;
ROLLBACK;
