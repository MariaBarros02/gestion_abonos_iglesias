BEGIN;
DO $$
DECLARE
  tipo bigint; persona bigint; usuario bigint; categoria bigint; recaudo bigint;
  etapa_primera bigint; etapa_segunda bigint; medio bigint; participante_prueba bigint;
  ahora timestamptz := clock_timestamp();
BEGIN
  INSERT INTO iglesia.tipo_documento(nombre) VALUES ('Tipo precio escalonado') RETURNING id INTO tipo;
  INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
  VALUES(tipo,'integrante-etapas-prueba','Integrante','Escalonado','1985-01-01','NR') RETURNING id INTO persona;
  INSERT INTO iglesia.integrante(id,estado) VALUES(persona,'activo');
  INSERT INTO iglesia.usuario(persona_id,correo,rol,estado)
  VALUES(persona,'etapas-ficticio@example.test','operador','pendiente') RETURNING id INTO usuario;
  INSERT INTO iglesia.categoria(nombre) VALUES('Etapas ficticias') RETURNING id INTO categoria;
  INSERT INTO iglesia.medio_pago(nombre) VALUES('Pago etapas ficticio') RETURNING id INTO medio;
  INSERT INTO iglesia.recaudo(nombre,categoria_id,modalidad,estado)
  VALUES('Recaudo escalonado de prueba',categoria,'escalonado','activo') RETURNING id INTO recaudo;
  INSERT INTO iglesia.etapa(recaudo_id,nombre) VALUES(recaudo,'Temprana') RETURNING id INTO etapa_primera;
  INSERT INTO iglesia.etapa(recaudo_id,nombre) VALUES(recaudo,'General') RETURNING id INTO etapa_segunda;
  INSERT INTO iglesia.etapa_version(etapa_id,recaudo_id,periodo,version_vigencia,precio,autor_id)
  VALUES (etapa_primera,recaudo,tstzrange(ahora-interval '2 days',ahora-interval '12 hours','[)'),
    tstzrange(ahora-interval '1 day',NULL,'[)'),80000,usuario),
    (etapa_segunda,recaudo,tstzrange(ahora-interval '12 hours',ahora+interval '2 days','[)'),
    tstzrange(ahora-interval '1 day',NULL,'[)'),110000,usuario);
  INSERT INTO iglesia.participante(recaudo_id,integrante_id,estado)
  VALUES(recaudo,persona,'activo') RETURNING id INTO participante_prueba;
  INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,anonimo,registrador_id,medio_id,
    tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
  VALUES(recaudo,participante_prueba,persona,true,usuario,medio,'abono',30000,'COP',
    ahora-interval '20 hours',ahora-interval '20 hours',gen_random_uuid(),'manual');
  IF EXISTS (SELECT 1 FROM iglesia.participante WHERE id=participante_prueba AND precio_adquirido IS NOT NULL)
    THEN RAISE EXCEPTION 'Un pago parcial congeló indebidamente el precio'; END IF;
  INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,anonimo,registrador_id,medio_id,
    tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
  VALUES(recaudo,participante_prueba,persona,true,usuario,medio,'abono',80000,'COP',
    ahora-interval '1 hour',ahora-interval '1 hour',gen_random_uuid(),'manual');
  IF NOT EXISTS (SELECT 1 FROM iglesia.participante WHERE id=participante_prueba
    AND precio_adquirido=110000 AND compromiso=110000)
    THEN RAISE EXCEPTION 'El pago completo no aseguró el precio vigente de 110.000'; END IF;
  IF NOT EXISTS (SELECT 1 FROM iglesia.precio_historial WHERE participante_id=participante_prueba
    AND precio=110000 AND asegurado)
    THEN RAISE EXCEPTION 'No quedó historial del precio adquirido'; END IF;
END $$;
ROLLBACK;
