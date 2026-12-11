BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Evita que un pago con hora desconocida altere precios adquiridos.
CREATE OR REPLACE FUNCTION iglesia.asegurar_precio_escalonado()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE part iglesia.participante%ROWTYPE; vigente numeric; neto numeric; fecha_efectiva timestamptz;
BEGIN
  IF NEW.participante_id IS NULL OR NEW.precision_recepcion<>'EXACT' THEN RETURN NEW; END IF;
  SELECT * INTO part FROM iglesia.participante WHERE id=NEW.participante_id FOR UPDATE;
  IF NOT FOUND OR part.estado<>'activo' OR NOT EXISTS
    (SELECT 1 FROM iglesia.recaudo WHERE id=part.recaudo_id AND modalidad='escalonado')
    THEN RETURN NEW; END IF;
  fecha_efectiva:=CASE WHEN NEW.tipo IN ('traslado_entrada','traslado_salida','devolucion','anulacion')
    THEN NEW.efectivo ELSE NEW.recepcion_original END;
  SELECT v.precio INTO vigente FROM iglesia.etapa_version v
    WHERE v.recaudo_id=part.recaudo_id AND v.periodo @> fecha_efectiva
      AND v.version_vigencia @> NEW.registrado ORDER BY v.id DESC LIMIT 1;
  SELECT coalesce(sum(CASE WHEN tipo IN ('abono','traslado_entrada') THEN monto ELSE -monto END),0)
    INTO neto FROM iglesia.movimiento WHERE participante_id=part.id AND precision_recepcion='EXACT';
  IF part.precio_adquirido IS NOT NULL AND neto<part.precio_adquirido THEN
    UPDATE iglesia.participante SET precio_adquirido=NULL,adquirido_en=NULL,compromiso=NULL WHERE id=part.id;
    INSERT INTO iglesia.precio_historial(participante_id,efectivo,precio,asegurado,causa,correlacion)
    VALUES(part.id,fecha_efectiva,part.precio_adquirido,false,'Ajuste de saldo',NEW.correlacion);
  ELSIF part.precio_adquirido IS NULL AND vigente IS NOT NULL AND neto>=vigente THEN
    UPDATE iglesia.participante SET precio_adquirido=vigente,adquirido_en=fecha_efectiva,compromiso=vigente WHERE id=part.id;
    INSERT INTO iglesia.precio_historial(participante_id,efectivo,precio,asegurado,causa,correlacion)
    VALUES(part.id,fecha_efectiva,vigente,true,'Precio escalonado cubierto',NEW.correlacion);
  END IF;
  RETURN NEW;
END $$;

-- Reevalúa solo el cupo del movimiento afectado sin desplazar reservas ajenas.
CREATE OR REPLACE FUNCTION iglesia.reevaluar_cupo_abono()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE reg record; evento iglesia.evento%ROWTYPE; minimo numeric; neto numeric;
  abonado_en_plazo numeric; usados integer; nuevo text;
BEGIN
  IF NEW.participante_id IS NULL OR NEW.precision_recepcion<>'EXACT' THEN RETURN NEW; END IF;
  SELECT i.id,i.evento_id,i.cupo,i.estado,i.vence,i.politica_id,
    pol.modalidad,pol.minimo,part.compromiso
    INTO reg FROM iglesia.participante part
    JOIN iglesia.inscripcion i ON i.id=part.inscripcion_id
    JOIN iglesia.politica_reserva pol ON pol.id=i.politica_id
    WHERE part.id=NEW.participante_id;
  IF NOT FOUND OR reg.estado<>'activa' OR reg.modalidad='inmediata' THEN RETURN NEW; END IF;
  SELECT * INTO evento FROM iglesia.evento WHERE id=reg.evento_id FOR UPDATE;
  IF NOT FOUND OR evento.estado<>'activo' THEN RETURN NEW; END IF;
  PERFORM 1 FROM iglesia.inscripcion WHERE id=reg.id FOR UPDATE;
  SELECT coalesce(sum(CASE WHEN m.tipo IN ('abono','traslado_entrada') THEN m.monto ELSE -m.monto END),0)
    INTO neto FROM iglesia.movimiento m WHERE m.participante_id=NEW.participante_id
    AND m.precision_recepcion='EXACT';
  minimo := least(reg.minimo,coalesce(reg.compromiso,reg.minimo));
  nuevo := NULL;
  IF reg.cupo='asegurado' AND neto<minimo THEN nuevo:='sin_asegurar'; END IF;
  IF reg.cupo IN ('temporal','sin_asegurar') AND neto>=minimo
      AND (reg.cupo<>'temporal' OR reg.vence>clock_timestamp()) THEN
    SELECT count(*) INTO usados FROM iglesia.inscripcion i WHERE i.evento_id=reg.evento_id
      AND i.id<>reg.id AND i.estado='activa'
      AND (i.cupo='asegurado' OR (i.cupo='temporal' AND i.vence>clock_timestamp()));
    IF evento.capacidad IS NULL OR usados<evento.capacidad THEN nuevo:='asegurado'; END IF;
  END IF;
  IF nuevo IS NULL OR nuevo=reg.cupo THEN RETURN NEW; END IF;
  UPDATE iglesia.inscripcion SET cupo=nuevo,
    confirmada=CASE WHEN nuevo='asegurado' THEN clock_timestamp() ELSE NULL END WHERE id=reg.id;
  INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,antes,despues,origen,resultado,correlacion)
  VALUES(NEW.registrador_id,'sistema','eventos','reevaluar_cupo_abono','inscripcion',reg.id::text,
    jsonb_build_object('cupo',reg.cupo),jsonb_build_object('cupo',nuevo),
    'sistema','exito',NEW.correlacion);
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS reevaluar_cupo_abono ON iglesia.movimiento;
CREATE TRIGGER reevaluar_cupo_abono AFTER INSERT ON iglesia.movimiento
FOR EACH ROW EXECUTE FUNCTION iglesia.reevaluar_cupo_abono();
COMMIT;
