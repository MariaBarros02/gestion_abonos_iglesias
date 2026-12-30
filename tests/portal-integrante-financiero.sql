-- Prueba transaccional del Portal de integrantes (migraciones 049-050).
-- Ejecutar exclusivamente en base de desarrollo/QA. Ningún dato persiste.
BEGIN;
DO $$
DECLARE
  documento_tipo bigint; pastor_persona bigint; pastor_id bigint;
  adulta bigint; tercero bigint; menor bigint; menor_a bigint; menor_b bigint; retirada bigint;
  categoria bigint; medio bigint; fondo bigint; politica bigint; consentimiento_a bigint; consentimiento_b bigint;
  cuenta bigint; cuenta_tercero bigint; cuenta_menor bigint; hash_a text:=repeat('a',64);
  hash_b text:=repeat('b',64); hash_m text:=repeat('m',64);
  hash_r text:=repeat('r',64); resumen jsonb; page jsonb;
  hoy date := current_date;
BEGIN
  INSERT INTO iglesia.tipo_documento(nombre) VALUES('Documento QA portal financiero')
    RETURNING id INTO documento_tipo;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(documento_tipo,'qa-portal-pastor','Pastoral','Prueba',hoy-interval '40 years','NR')
    RETURNING id INTO pastor_persona;
  INSERT INTO iglesia.usuario(persona_id,correo,hash_clave,rol,estado)
    VALUES(pastor_persona,'pastor-portal-qa@example.test','hash-de-prueba','pastoral','activo')
    RETURNING id INTO pastor_id;
  INSERT INTO iglesia.politica_privacidad(version,contenido,publicada,autor_id)
    VALUES('qa-financiero-'||gen_random_uuid(),'Política de pruebas',
      clock_timestamp()-interval '1 day',pastor_id) RETURNING id INTO politica;
  INSERT INTO iglesia.categoria(nombre) VALUES('Recaudos QA portal') RETURNING id INTO categoria;
  INSERT INTO iglesia.medio_pago(nombre) VALUES('Efectivo QA portal') RETURNING id INTO medio;
  INSERT INTO iglesia.recaudo(nombre,categoria_id,modalidad,precio,estado)
    VALUES('Recaudo financiero de prueba',categoria,'fijo',100000,'activo')
    RETURNING id INTO fondo;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(documento_tipo,'00000012345','Persona','Adulta',hoy-interval '28 years','NR')
    RETURNING id INTO adulta;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(documento_tipo,'qa-portal-tercero','Otra','Persona',hoy-interval '28 years','NR')
    RETURNING id INTO tercero;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(documento_tipo,'qa-portal-menor','Persona','Menor',hoy-interval '12 years','NR')
    RETURNING id INTO menor;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(documento_tipo,'qa-portal-retirado','Persona','Retirada',hoy-interval '50 years','NR')
    RETURNING id INTO retirada;
  INSERT INTO iglesia.integrante(id,estado) VALUES(adulta,'activo'),(tercero,'activo'),
    (menor,'activo'),(retirada,'retirado');
  INSERT INTO iglesia.consentimiento(integrante_id,politica_id,estado,medio)
    VALUES(adulta,politica,'aceptado','qa'),(tercero,politica,'aceptado','qa'),
      (menor,politica,'aceptado','qa'),(retirada,politica,'aceptado','qa');
  IF NOT acceso.abrir_consulta_integrante(hash_a,documento_tipo,'00000012345',18) THEN
    RAISE EXCEPTION 'Adulto con ceros iniciales no autorizado'; END IF;
  IF acceso.abrir_consulta_integrante(hash_m,documento_tipo,'qa-portal-menor',18) THEN
    RAISE EXCEPTION 'Menor recibió sesión'; END IF;
  IF acceso.abrir_consulta_integrante(repeat('x',64),documento_tipo,'no-existe',18) THEN
    RAISE EXCEPTION 'Documento inexistente recibió sesión'; END IF;
  -- La consulta de menor requiere código entregado por Pastoral y autorización
  -- de representación aprobada en el consentimiento vigente.
  IF acceso.abrir_consulta_menor(repeat('d',64),documento_tipo,
    'qa-portal-menor',repeat('e',64),18) THEN
    RAISE EXCEPTION 'Menor consultó sin código emitido'; END IF;
  UPDATE iglesia.consentimiento SET representante_nombre='Representante QA',
    representante_documento='documento-representante-qa',
    representante_relacion='madre'
  WHERE integrante_id=menor;
  INSERT INTO iglesia.validacion_menor(consentimiento_id,responsable_id,resultado,evidencia,
    comprobada_representacion,comprobada_autorizacion)
    SELECT c.id,pastor_id,'aprobado','Evidencia QA',true,true
    FROM iglesia.consentimiento c WHERE c.integrante_id=menor;
  INSERT INTO iglesia.codigo_consulta_menor(integrante_id,hash_codigo,inicio,fin,creador_id)
    VALUES(menor,repeat('e',64),clock_timestamp()-interval '1 minute',
      clock_timestamp()+interval '30 minutes',pastor_id);
  IF acceso.abrir_consulta_menor(repeat('d',64),documento_tipo,
    'qa-portal-tercero',repeat('e',64),18) THEN
    RAISE EXCEPTION 'Código de menor utilizado para consultar a tercero'; END IF;
  IF NOT acceso.abrir_consulta_menor(repeat('d',64),documento_tipo,
    'qa-portal-menor',repeat('e',64),18) THEN
    RAISE EXCEPTION 'Menor autorizado no abrió su sesión con código'; END IF;
  IF acceso.integrante_de_consulta(repeat('d',64),false)<>menor THEN
    RAISE EXCEPTION 'Sesión menor enlazada a identidad incorrecta'; END IF;
  IF acceso.abrir_consulta_menor(repeat('f',64),documento_tipo,
    'qa-portal-menor',repeat('e',64),18) THEN
    RAISE EXCEPTION 'Se reutilizó código de un solo uso'; END IF;
  INSERT INTO iglesia.participante(recaudo_id,integrante_id,estado,compromiso)
    VALUES(fondo,menor,'activo',120000) RETURNING id INTO cuenta_menor;
  INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,pagador_id,
      registrador_id,medio_id,tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
    VALUES(fondo,cuenta_menor,menor,menor,pastor_id,medio,'abono',15000,'COP',
      clock_timestamp()-interval '1 hour',clock_timestamp()-interval '1 hour',
      gen_random_uuid(),'manual');
  SELECT acceso.resumen_consulta_integrante(repeat('d',64)) INTO resumen;
  IF (resumen->'indicadores'->>'abonado')::numeric<>15000 OR
     (resumen->'indicadores'->>'pendiente')::numeric<>105000 THEN
    RAISE EXCEPTION 'Saldos del menor no se consultaron correctamente: %',resumen; END IF;
  SELECT acceso.movimientos_unificados_integrante(repeat('d',64),
      NULL,NULL,'','','',10,0) INTO page;
  IF (page->>'total')::integer<>1 THEN
    RAISE EXCEPTION 'Historial del menor no se consultó: %',page; END IF;
  UPDATE iglesia.codigo_consulta_menor SET revocado=clock_timestamp()
    WHERE hash_codigo=repeat('e',64);
  BEGIN
    PERFORM acceso.integrante_de_consulta(repeat('d',64),false);
    RAISE EXCEPTION 'Sesión de menor siguió vigente con código revocado';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  -- Código general: un mismo código permite dos menores distintos, manteniendo
  -- el documento y la validación pastoral propia de cada integrante.
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(documento_tipo,'qa-menor-general-a','Menor','General A',hoy-interval '11 years','NR')
    RETURNING id INTO menor_a;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
    VALUES(documento_tipo,'qa-menor-general-b','Menor','General B',hoy-interval '13 years','NR')
    RETURNING id INTO menor_b;
  INSERT INTO iglesia.integrante(id,estado) VALUES(menor_a,'activo'),(menor_b,'activo');
  INSERT INTO iglesia.consentimiento(integrante_id,politica_id,estado,medio,
      representante_nombre,representante_documento,representante_relacion)
    VALUES(menor_a,politica,'aceptado','qa','Representante A','rep-a','madre')
    RETURNING id INTO consentimiento_a;
  INSERT INTO iglesia.consentimiento(integrante_id,politica_id,estado,medio,
      representante_nombre,representante_documento,representante_relacion)
    VALUES(menor_b,politica,'aceptado','qa','Representante B','rep-b','padre')
    RETURNING id INTO consentimiento_b;
  INSERT INTO iglesia.validacion_menor(consentimiento_id,responsable_id,resultado,evidencia,
    comprobada_representacion,comprobada_autorizacion)
    VALUES(consentimiento_a,pastor_id,'aprobado','Validación QA A',true,true),
          (consentimiento_b,pastor_id,'aprobado','Validación QA B',true,true);
  INSERT INTO iglesia.codigo_consulta_menor(
      integrante_id,hash_codigo,codigo_visible,inicio,fin,creador_id,alcance,limite)
    VALUES(NULL,repeat('4',64),'ABC123',
      clock_timestamp()-interval '1 minute',clock_timestamp()+interval '2 days',
      pastor_id,'general',2);
  IF NOT acceso.abrir_consulta_menor(repeat('5',64),documento_tipo,
    'qa-menor-general-a',repeat('4',64),18) THEN
    RAISE EXCEPTION 'Código general no abrió consulta del primer menor'; END IF;
  IF NOT acceso.abrir_consulta_menor(repeat('6',64),documento_tipo,
    'qa-menor-general-b',repeat('4',64),18) THEN
    RAISE EXCEPTION 'Código general no abrió consulta del segundo menor'; END IF;
  IF acceso.integrante_de_consulta(repeat('5',64),false)<>menor_a
     OR acceso.integrante_de_consulta(repeat('6',64),false)<>menor_b THEN
    RAISE EXCEPTION 'Sesiones generales mezclan menores'; END IF;
  IF acceso.abrir_consulta_menor(repeat('7',64),documento_tipo,
    'qa-menor-general-b',repeat('4',64),18) THEN
    RAISE EXCEPTION 'Se sobrepasó el límite del código general'; END IF;
  -- La consulta de adultos no necesita el código del menor.
  IF NOT acceso.abrir_consulta_integrante(hash_r,documento_tipo,'qa-portal-retirado',18) THEN
    RAISE EXCEPTION 'Integrante retirado no puede consultar su historial'; END IF;
  IF NOT acceso.abrir_consulta_integrante(hash_b,documento_tipo,'qa-portal-tercero',18) THEN
    RAISE EXCEPTION 'Segundo integrante sin sesión'; END IF;
  INSERT INTO iglesia.participante(recaudo_id,integrante_id,estado,compromiso)
    VALUES(fondo,adulta,'activo',100000) RETURNING id INTO cuenta;
  INSERT INTO iglesia.participante(recaudo_id,integrante_id,estado,compromiso)
    VALUES(fondo,tercero,'activo',100000) RETURNING id INTO cuenta_tercero;
  INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,pagador_id,
      registrador_id,medio_id,tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
    VALUES(fondo,cuenta,adulta,adulta,pastor_id,medio,'abono',30000,'COP',
      clock_timestamp()-interval '1 hour',clock_timestamp()-interval '1 hour',gen_random_uuid(),'manual');
  INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,pagador_id,
      registrador_id,medio_id,tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
    VALUES(fondo,cuenta_tercero,tercero,adulta,pastor_id,medio,'abono',50000,'COP',
      clock_timestamp()-interval '1 hour',clock_timestamp()-interval '1 hour',gen_random_uuid(),'manual');
  INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,pagador_id,
      registrador_id,medio_id,tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
    VALUES(fondo,cuenta,adulta,tercero,pastor_id,medio,'abono',10000,'COP',
      clock_timestamp()-interval '1 hour',clock_timestamp()-interval '1 hour',gen_random_uuid(),'manual');
  SELECT acceso.resumen_consulta_integrante(hash_a) INTO resumen;
  IF (resumen->'indicadores'->>'abonado')::numeric<>40000
     OR (resumen->'indicadores'->>'pendiente')::numeric<>60000
     OR (resumen->>'entregado')::numeric<>80000 THEN
    RAISE EXCEPTION 'Dinero entregado y beneficio recibido mezclados: %',resumen; END IF;
  IF jsonb_array_length(resumen->'compromisos')<>1 THEN
    RAISE EXCEPTION 'Se expuso un compromiso ajeno'; END IF;
  SELECT acceso.movimientos_consulta_integrante(hash_a,'abonos',NULL,NULL,'','',NULL,10,0) INTO page;
  IF (page->>'total')::integer<>2 THEN RAISE EXCEPTION 'Abonos propios incorrectos: %',page; END IF;
  SELECT acceso.movimientos_consulta_integrante(hash_a,'entregados',NULL,NULL,'','',NULL,10,0) INTO page;
  IF (page->>'total')::integer<>2 THEN RAISE EXCEPTION 'Aportes entregados incorrectos: %',page; END IF;
  SELECT acceso.movimientos_consulta_integrante(hash_a,'recibidos',NULL,NULL,'','',NULL,10,0) INTO page;
  IF (page->>'total')::integer<>1 THEN RAISE EXCEPTION 'Aporte de tercero ausente: %',page; END IF;
  SELECT acceso.movimientos_consulta_integrante(hash_b,'abonos',NULL,NULL,'','',NULL,10,0) INTO page;
  IF (page->>'total')::integer<>1 THEN RAISE EXCEPTION 'Sesión ajena ve movimientos incorrectos'; END IF;
  SELECT acceso.detalle_movimientos_compromiso(hash_a,cuenta,10,0) INTO page;
  IF (page->>'total')::integer<>2 THEN
    RAISE EXCEPTION 'Detalle propio omitió movimientos'; END IF;
  BEGIN
    PERFORM acceso.detalle_movimientos_compromiso(hash_a,cuenta_tercero,10,0);
    RAISE EXCEPTION 'Se permitió IDOR sobre compromiso de tercero';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  -- Historial RF-048/049: un identificador por registro aun siendo pagador y beneficiario.
  SELECT acceso.movimientos_unificados_integrante(hash_a,NULL,NULL,'','','',10,0) INTO page;
  IF (page->>'total')::int<>3 OR jsonb_array_length(page->'items')<>3 OR
     (SELECT count(DISTINCT (x->>'id')) FROM jsonb_array_elements(page->'items') x)<>3
  THEN RAISE EXCEPTION 'Historial unificado duplicó o perdió movimientos: %',page; END IF;
  SELECT acceso.movimientos_unificados_integrante(hash_a,NULL,NULL,'','','propio',10,0) INTO page;
  IF (page->>'total')::int<>1 THEN RAISE EXCEPTION 'Abono propio incorrecto: %',page; END IF;
  SELECT acceso.movimientos_unificados_integrante(hash_a,NULL,NULL,'','','para_otros',10,0) INTO page;
  IF (page->>'total')::int<>1 THEN RAISE EXCEPTION 'Aporte a tercero incorrecto: %',page; END IF;
  SELECT acceso.movimientos_unificados_integrante(hash_a,NULL,NULL,'','','recibido',10,0) INTO page;
  IF (page->>'total')::int<>1 THEN RAISE EXCEPTION 'Aporte recibido incorrecto: %',page; END IF;
  SELECT acceso.movimientos_unificados_integrante(hash_a,NULL,NULL,'rEcAuDo','','',10,0) INTO page;
  IF (page->>'total')::int<>3 THEN RAISE EXCEPTION 'Búsqueda global por coincidencia: %',page; END IF;
  SELECT acceso.movimientos_unificados_integrante(hash_b,NULL,NULL,'','','',10,0) INTO page;
  IF (page->>'total')::int<>2 THEN RAISE EXCEPTION 'Movimientos no aislados por sesión: %',page; END IF;

  INSERT INTO iglesia.movimiento(recaudo_id,beneficiario_id,pagador_id,
      registrador_id,medio_id,tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
    VALUES(fondo,NULL,adulta,pastor_id,medio,'abono',50000,'COP',
      clock_timestamp()-interval '1 hour',clock_timestamp()-interval '1 hour',gen_random_uuid(),'manual');
  SELECT acceso.movimientos_unificados_integrante(hash_a,NULL,NULL,'','','voluntario',10,0) INTO page;
  IF (page->>'total')::int<>1 THEN RAISE EXCEPTION 'Donación voluntaria no visible: %',page; END IF;
  -- Dos pagos distintos con mismo importe y fecha son dos registros legítimos.
  INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,pagador_id,
      registrador_id,medio_id,tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
    SELECT fondo,cuenta,adulta,adulta,pastor_id,medio,'abono',500,'COP',
      clock_timestamp()-interval '1 hour',clock_timestamp()-interval '1 hour',
      gen_random_uuid(),'manual' FROM generate_series(1,2);
  SELECT acceso.movimientos_unificados_integrante(hash_a,NULL,NULL,'','','',10,0) INTO page;
  IF (page->>'total')::int<>6 OR jsonb_array_length(page->'items')<>6 OR
    (SELECT count(DISTINCT (x->>'id')) FROM jsonb_array_elements(page->'items') x)<>6
  THEN RAISE EXCEPTION 'Movimientos legítimos iguales colapsaron: %',page; END IF;
  SELECT acceso.movimientos_unificados_integrante(hash_a,NULL,NULL,'','','',3,3) INTO page;
  IF (page->>'total')::int<>6 OR jsonb_array_length(page->'items')<>3
  THEN RAISE EXCEPTION 'Paginación filtrada incorrecta: %',page; END IF;
  BEGIN
    PERFORM acceso.movimientos_unificados_integrante(hash_a,NULL,NULL,'','','',11,0);
    RAISE EXCEPTION 'Se admitió límite mayor a diez';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    -- Revocar consentimiento debe invalidar la sesión sin esperar su vencimiento.
  INSERT INTO iglesia.consentimiento(integrante_id,politica_id,estado,medio)
  VALUES(retirada,politica,'retirado','qa');
  BEGIN
    PERFORM acceso.sesion_consulta_integrante(hash_r);
    RAISE EXCEPTION 'Se permitió consultar después de revocar consentimiento';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  IF acceso.abrir_consulta_integrante(repeat('c',64),documento_tipo,'qa-portal-retirado',18)
  THEN RAISE EXCEPTION 'Se reabrió sesión con consentimiento revocado'; END IF;
  -- Una pérdida de elegibilidad debe revocar efectivamente la consulta.
  UPDATE iglesia.integrante SET estado='archivado' WHERE id=tercero;
  BEGIN
    PERFORM acceso.resumen_consulta_integrante(hash_b);
    RAISE EXCEPTION 'Integrante archivado conservó acceso';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  UPDATE iglesia.sesion SET ultima_actividad=clock_timestamp()-interval '11 minutes'
    WHERE hash_token=hash_a;
  BEGIN
    PERFORM acceso.resumen_consulta_integrante(hash_a);
    RAISE EXCEPTION 'Sesión expirada siguió activa';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM acceso.cerrar_consulta_integrante(hash_b);
  BEGIN
    PERFORM acceso.sesion_consulta_integrante(hash_b);
    RAISE EXCEPTION 'Sesión cerrada reutilizable';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
