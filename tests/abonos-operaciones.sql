BEGIN;
DO $$
DECLARE pastor bigint; oper bigint; tipo bigint; persona1 bigint; persona2 bigint;
  actor_persona1 bigint; actor_persona2 bigint;
  categoria bigint; medio bigint; fondo bigint; p1 bigint; p2 bigint;
  creado jsonb; corregido jsonb; devuelto jsonb; trasladado jsonb; historico jsonb;
  token_p text := 'prueba-abonos-pastoral'; token_o text := 'prueba-abonos-operador';
BEGIN
  -- No reutilizar cuentas de otras suites: la prueba admin-http cambia sus estados.
  SELECT id INTO tipo FROM iglesia.tipo_documento ORDER BY id LIMIT 1;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(tipo,'abonos-actor-pastoral','Pastoral','Abonos','1980-01-01','NR') RETURNING id INTO actor_persona1;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(tipo,'abonos-actor-operador','Operador','Abonos','1980-01-01','NR') RETURNING id INTO actor_persona2;
  INSERT INTO iglesia.usuario(persona_id,correo,hash_clave,rol,estado)
    VALUES(actor_persona1,'abonos-test-pastoral@example.test','hash-solo-sesion','pastoral','activo') RETURNING id INTO pastor;
  INSERT INTO iglesia.usuario(persona_id,correo,hash_clave,rol,estado)
    VALUES(actor_persona2,'abonos-test-operador@example.test','hash-solo-sesion','operador','activo') RETURNING id INTO oper;
  INSERT INTO iglesia.sesion(usuario_id,hash_token,vence)
    VALUES(pastor,token_p,clock_timestamp()+interval '10 minutes'),
          (oper,token_o,clock_timestamp()+interval '10 minutes');
  INSERT INTO iglesia.tipo_documento(nombre) VALUES('Tipo abonos prueba') RETURNING id INTO tipo;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(tipo,'abonos-prueba-1','Prueba','Origen','1990-01-01','NR') RETURNING id INTO persona1;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(tipo,'abonos-prueba-2','Prueba','Destino','1990-01-01','NR') RETURNING id INTO persona2;
  INSERT INTO iglesia.integrante(id,estado) VALUES(persona1,'activo'),(persona2,'activo');
  INSERT INTO iglesia.categoria(nombre) VALUES('Categoria abonos prueba') RETURNING id INTO categoria;
  INSERT INTO iglesia.medio_pago(nombre) VALUES('Medio abonos prueba') RETURNING id INTO medio;
  INSERT INTO iglesia.recaudo(nombre,categoria_id,modalidad,precio,estado)
    VALUES('Recaudo prueba abonos',categoria,'fijo',80000,'activo') RETURNING id INTO fondo;
  INSERT INTO iglesia.participante(recaudo_id,integrante_id,estado,compromiso)
    VALUES(fondo,persona1,'activo',80000) RETURNING id INTO p1;
  INSERT INTO iglesia.participante(recaudo_id,integrante_id,estado,compromiso)
    VALUES(fondo,persona2,'activo',80000) RETURNING id INTO p2;
  IF (acceso.catalogos_abonos(token_p)->'recaudos') IS NULL
    THEN RAISE EXCEPTION 'Catalogos financieros no disponibles'; END IF;
  creado:=acceso.operar_abono(token_o,'registrar',jsonb_build_object(
    'recaudo_id',fondo,'participante_id',p1,'tipo_pagador','anonimo',
    'monto',60000,'medio_id',medio,'precision_recepcion','EXACT',
    'recepcion_original',clock_timestamp()-interval '1 hour'));
  IF creado->>'id' IS NULL THEN RAISE EXCEPTION 'Registro fallido: %',creado; END IF;
  IF (SELECT abonado FROM iglesia.saldo_participante WHERE id=p1)<>60000
    THEN RAISE EXCEPTION 'Saldo tras abono incorrecto'; END IF;
  devuelto:=acceso.operar_abono(token_o,'devolver',jsonb_build_object(
    'origen_id',(creado->>'id')::bigint,'monto',20000,'medio_id',medio,'motivo','Devolución de prueba'));
  IF devuelto->>'id' IS NULL OR
    (SELECT abonado FROM iglesia.saldo_participante WHERE id=p1)<>40000
    THEN RAISE EXCEPTION 'Devolución parcial incorrecta: %',devuelto; END IF;
  IF (acceso.operar_abono(token_o,'devolver',jsonb_build_object(
    'origen_id',(creado->>'id')::bigint,'monto',50000,'medio_id',medio,'motivo','Exceso'))->>'error')
    <> 'excede_disponible'
    THEN RAISE EXCEPTION 'Se aceptó devolución superior al disponible'; END IF;
  trasladado:=acceso.operar_abono(token_o,'trasladar',jsonb_build_object(
    'origen_id',(creado->>'id')::bigint,'destino_id',p2,'monto',10000,
    'medio_id',medio,'motivo','Traslado de prueba'));
  IF trasladado->>'relacionado' IS NULL OR
    (SELECT abonado FROM iglesia.saldo_participante WHERE id=p1)<>30000 OR
    (SELECT abonado FROM iglesia.saldo_participante WHERE id=p2)<>10000
    THEN RAISE EXCEPTION 'Traslado no fue atómico: %',trasladado; END IF;
  historico:=acceso.operar_abono(token_p,'registrar',jsonb_build_object(
    'recaudo_id',fondo,'participante_id',p1,'tipo_pagador','anonimo','monto',1000,
    'medio_id',medio,'precision_recepcion','DATE_ONLY','fecha_recepcion','2020-01-05'));
  IF historico->>'id' IS NULL OR
    (SELECT importe_por_conciliar FROM iglesia.saldo_participante WHERE id=p1)<>1000 OR
    (SELECT abonado FROM iglesia.saldo_participante WHERE id=p1)<>30000
    THEN RAISE EXCEPTION 'Fecha sola alteró saldo o no se registró: %',historico; END IF;
  -- RF-047: se permiten los ajustes históricos con la misma precisión de origen.
  devuelto:=acceso.operar_abono(token_o,'devolver',jsonb_build_object(
    'origen_id',(historico->>'id')::bigint,'monto',1000,'medio_id',medio,
    'motivo','Devolución de recepción histórica sin hora'));
  IF devuelto->>'id' IS NULL OR
    (SELECT precision_recepcion FROM iglesia.movimiento WHERE id=(devuelto->>'id')::bigint)<>'DATE_ONLY'
    OR (SELECT importe_por_conciliar FROM iglesia.saldo_participante WHERE id=p1)<>0
    OR (SELECT abonado FROM iglesia.saldo_participante WHERE id=p1)<>30000
    THEN RAISE EXCEPTION 'Devolución histórica alteró saldos: %',devuelto; END IF;
  historico:=acceso.operar_abono(token_p,'registrar',jsonb_build_object(
    'recaudo_id',fondo,'participante_id',p1,'tipo_pagador','anonimo','monto',1500,
    'medio_id',medio,'precision_recepcion','DATE_ONLY','fecha_recepcion','2020-01-05'));
  trasladado:=acceso.operar_abono(token_o,'trasladar',jsonb_build_object(
    'origen_id',(historico->>'id')::bigint,'destino_id',p2,'monto',1500,
    'medio_id',medio,'motivo','Traslado histórico sin hora'));
  IF trasladado->>'relacionado' IS NULL OR
     (SELECT importe_por_conciliar FROM iglesia.saldo_participante WHERE id=p1)<>0 OR
     (SELECT importe_por_conciliar FROM iglesia.saldo_participante WHERE id=p2)<>1500 OR
     (SELECT abonado FROM iglesia.saldo_participante WHERE id=p2)<>10000
    THEN RAISE EXCEPTION 'Traslado histórico alteró saldos: %',trasladado; END IF;
  historico:=acceso.operar_abono(token_p,'registrar',jsonb_build_object(
    'recaudo_id',fondo,'participante_id',p1,'tipo_pagador','anonimo','monto',2500,
    'medio_id',medio,'precision_recepcion','DATE_ONLY','fecha_recepcion','2020-01-05'));
  corregido:=acceso.operar_abono(token_o,'corregir',jsonb_build_object(
    'origen_id',(historico->>'id')::bigint,'monto',2500,'nuevo_monto',3000,
    'medio_id',medio,'motivo','Corrección histórica de importe'));
  IF corregido->>'relacionado' IS NULL OR
    (SELECT importe_por_conciliar FROM iglesia.saldo_participante WHERE id=p1)<>3000
    OR (SELECT precision_recepcion FROM iglesia.movimiento WHERE id=(corregido->>'relacionado')::bigint)<>'DATE_ONLY'
    THEN RAISE EXCEPTION 'Corrección histórica fallida: %',corregido; END IF;
  IF (acceso.operar_abono(token_p,'anular',jsonb_build_object(
    'origen_id',(creado->>'id')::bigint,'monto',60000,'medio_id',medio,
    'motivo','No permitir ajuste de movimiento parcialmente reversado'))->>'error')
    <> 'movimiento_ya_ajustado'
    THEN RAISE EXCEPTION 'Permitió anular después de ajustes'; END IF;
END $$;
ROLLBACK;
