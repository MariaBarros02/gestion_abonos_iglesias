BEGIN;
DO $$
DECLARE doc bigint; pastor_person bigint; pastor bigint; persona bigint;
  cat bigint; medio bigint; fondo bigint; primer bigint; devolucion bigint;
  token text := 'busqueda-abonos-pruebas'; result jsonb; idx int;
BEGIN
  INSERT INTO iglesia.tipo_documento(nombre) VALUES('Documento buscador abonos') RETURNING id INTO doc;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(doc,'actor-buscador','Pastoral','Pruebas','1980-01-01','NR') RETURNING id INTO pastor_person;
  INSERT INTO iglesia.usuario(persona_id,correo,hash_clave,rol,estado)
    VALUES(pastor_person,'busqueda-abonos@example.test','hash-pruebas','pastoral','activo') RETURNING id INTO pastor;
  INSERT INTO iglesia.sesion(usuario_id,hash_token,vence)
    VALUES(pastor,token,clock_timestamp()+interval '10 minutes');
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(doc,'persona-buscador','María José','Muñoz','1990-01-01','NR') RETURNING id INTO persona;
  INSERT INTO iglesia.integrante(id,estado) VALUES(persona,'activo');
  INSERT INTO iglesia.categoria(nombre) VALUES('Categoría buscador') RETURNING id INTO cat;
  INSERT INTO iglesia.medio_pago(nombre) VALUES('Medio buscador') RETURNING id INTO medio;
  INSERT INTO iglesia.recaudo(nombre,descripcion,categoria_id,modalidad,precio,estado)
    VALUES('Retiro Búsqueda Único','Pastoral y jóvenes',cat,'fijo',80000,'activo') RETURNING id INTO fondo;
  FOR idx IN 1..125 LOOP
    INSERT INTO iglesia.movimiento(recaudo_id,beneficiario_id,anonimo,registrador_id,medio_id,
      tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
    VALUES(fondo,persona,true,pastor,medio,'abono',
      CASE WHEN idx=1 THEN 80000 ELSE 100+idx END,'COP',
      '2020-01-05 12:00:00-05'::timestamptz,'2020-01-05 12:00:00-05'::timestamptz,
      gen_random_uuid(),'manual') RETURNING id INTO primer;
    IF idx=1 THEN devolucion:=primer; END IF;
  END LOOP;
  result:=acceso.buscar_movimientos_abonos(token,100,0,'busqueda unico');
  IF (result->>'total')::int<>125 OR jsonb_array_length(result->'items')<>100
    THEN RAISE EXCEPTION 'Primera página y búsqueda de recaudo'; END IF;
  result:=acceso.buscar_movimientos_abonos(token,100,100,'búsqueda único');
  IF (result->>'total')::int<>125 OR jsonb_array_length(result->'items')<>25
    THEN RAISE EXCEPTION 'Segunda página'; END IF;
  result:=acceso.buscar_movimientos_abonos(token,100,0,'maria jose munoz');
  IF (result->>'total')::int<>125 THEN RAISE EXCEPTION 'Beneficiario'; END IF;
  result:=acceso.buscar_movimientos_abonos(token,100,0,'pastoral y jovenes');
  IF (result->>'total')::int<>125 THEN RAISE EXCEPTION 'Descripción'; END IF;
  result:=acceso.buscar_movimientos_abonos(token,100,0,'80.000,00');
  IF (result->>'total')::int<>1 OR (result->'items'->0->>'id')::bigint<>devolucion
    THEN RAISE EXCEPTION 'Monto'; END IF;
  result:=acceso.buscar_movimientos_abonos(token,100,0,'abono');
  IF (result->>'total')::int<>125 THEN RAISE EXCEPTION 'Tipo'; END IF;
  result:=acceso.buscar_movimientos_abonos(token,100,0,'05/01/2020');
  IF (result->>'total')::int<>125 THEN RAISE EXCEPTION 'Fecha recepción'; END IF;
  result:=acceso.buscar_movimientos_abonos(token,100,0,
    to_char(clock_timestamp() AT TIME ZONE 'America/Bogota','DD/MM/YYYY'));
  IF (result->>'total')::int<125 THEN RAISE EXCEPTION 'Fecha registro'; END IF;
  result:=acceso.buscar_movimientos_abonos(token,100,0,'nunca-existe-esta-frase');
  IF (result->>'total')::int<>0 OR jsonb_array_length(result->'items')<>0
    THEN RAISE EXCEPTION 'Sin resultados'; END IF;
END $$;
ROLLBACK;
