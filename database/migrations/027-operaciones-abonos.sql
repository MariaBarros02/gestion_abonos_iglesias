BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- RF-041/047: los catálogos administrativos se entregan únicamente a roles operativos.
CREATE OR REPLACE FUNCTION acceso.catalogos_abonos(p_sesion text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; salida jsonb;
BEGIN
  SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral','operador']);
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT jsonb_build_object(
    'moneda',(SELECT moneda FROM iglesia.instancia WHERE id=1),
    'zona',(SELECT zona_horaria FROM iglesia.instancia WHERE id=1),
    'recaudos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nombre',nombre,'modalidad',modalidad) ORDER BY nombre),'[]'::jsonb)
      FROM iglesia.recaudo WHERE estado='activo'),
    'medios',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nombre',nombre) ORDER BY nombre),'[]'::jsonb)
      FROM iglesia.medio_pago WHERE activo),
    'participantes',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'recaudo_id',p.recaudo_id,
      'beneficiario_id',p.integrante_id,'nombre',concat_ws(' ',per.nombres,per.apellidos),
      'documento',per.documento,'abonado',sp.abonado,'pendiente',sp.pendiente,'excedente',sp.excedente,
      'cupo',i.cupo,'evento_id',i.evento_id) ORDER BY per.nombres,per.apellidos),'[]'::jsonb)
      FROM iglesia.participante p JOIN iglesia.persona per ON per.id=p.integrante_id
      JOIN iglesia.integrante integ ON integ.id=p.integrante_id
      LEFT JOIN iglesia.saldo_participante sp ON sp.id=p.id
      LEFT JOIN iglesia.inscripcion i ON i.id=p.inscripcion_id
      WHERE p.estado='activo' AND integ.estado='activo' AND NOT integ.tratamiento_restringido),
    'integrantes',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',per.id,
      'nombre',concat_ws(' ',per.nombres,per.apellidos),'documento',per.documento) ORDER BY per.nombres,per.apellidos),'[]'::jsonb)
      FROM iglesia.integrante integ JOIN iglesia.persona per ON per.id=integ.id
      WHERE integ.estado='activo' AND NOT integ.tratamiento_restringido)
  ) INTO salida;
  RETURN salida;
END $$;

-- Registra una operación íntegra o la rechaza antes de crear movimientos.
-- Las escrituras se mantienen en una transacción y en un único límite de autorización SQL.
CREATE OR REPLACE FUNCTION acceso.operar_abono(p_sesion text,p_accion text,p_datos jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; fuente iglesia.movimiento%ROWTYPE; dest iglesia.participante%ROWTYPE;
  part iglesia.participante%ROWTYPE; fund iglesia.recaudo%ROWTYPE;
  recibo timestamptz; fecha date; precision text; zona text; moneda text;
  monto numeric; disponible numeric; nuevo bigint; entrada bigint; rel uuid := gen_random_uuid();
  medio bigint; pagador bigint; externo text; anonimo boolean; beneficiario bigint;
  excepcion boolean; motivo text; objetivo bigint; evento bigint; saldo numeric;
BEGIN
  SELECT * INTO actor FROM acceso.actor_operativo(p_sesion,ARRAY['pastoral','operador']);
  IF NOT FOUND THEN RETURN jsonb_build_object('error','denegado'); END IF;
  IF p_accion NOT IN ('registrar','anular','corregir','devolver','trasladar') THEN
    RETURN jsonb_build_object('error','accion_invalida');
  END IF;
  SELECT i.moneda,i.zona_horaria INTO moneda,zona FROM iglesia.instancia i WHERE i.id=1;
  monto := (p_datos->>'monto')::numeric;
  motivo := nullif(btrim(coalesce(p_datos->>'motivo','')),'');
  IF monto IS NULL OR monto<=0 OR monto>9999999999999999.99 OR scale(monto)>2 THEN
    RETURN jsonb_build_object('error','monto_invalido'); END IF;
  medio := (p_datos->>'medio_id')::bigint;
  IF NOT EXISTS (SELECT 1 FROM iglesia.medio_pago WHERE id=medio AND activo) THEN
    RETURN jsonb_build_object('error','medio_invalido'); END IF;

  IF p_accion='registrar' THEN
    SELECT * INTO fund FROM iglesia.recaudo WHERE id=(p_datos->>'recaudo_id')::bigint FOR UPDATE;
    IF NOT FOUND OR fund.estado<>'activo' OR (fund.fin IS NOT NULL AND fund.fin<=clock_timestamp()) THEN
      RETURN jsonb_build_object('error','recaudo_no_disponible'); END IF;
    IF p_datos->>'participante_id' IS NOT NULL THEN
      SELECT * INTO part FROM iglesia.participante WHERE id=(p_datos->>'participante_id')::bigint FOR UPDATE;
      IF NOT FOUND OR part.recaudo_id<>fund.id OR part.estado<>'activo' THEN
        RETURN jsonb_build_object('error','participante_invalido'); END IF;
      beneficiario:=part.integrante_id;
      IF NOT EXISTS(SELECT 1 FROM iglesia.integrante WHERE id=beneficiario AND estado='activo' AND NOT tratamiento_restringido) THEN
        RETURN jsonb_build_object('error','beneficiario_inactivo'); END IF;
      IF EXISTS(SELECT 1 FROM iglesia.evento e WHERE e.recaudo_id=fund.id)
        AND NOT EXISTS(SELECT 1 FROM iglesia.inscripcion i WHERE i.id=part.inscripcion_id AND i.estado='activa') THEN
        RETURN jsonb_build_object('error','inscripcion_requerida'); END IF;
    ELSIF fund.modalidad<>'voluntario' THEN
      RETURN jsonb_build_object('error','participante_requerido');
    END IF;
    precision:=coalesce(p_datos->>'precision_recepcion','EXACT');
    fecha:=(p_datos->>'fecha_recepcion')::date;
    recibo:=(p_datos->>'recepcion_original')::timestamptz;
    IF precision NOT IN ('EXACT','DATE_ONLY') OR
      (precision='EXACT' AND recibo IS NULL) OR
      (precision='DATE_ONLY' AND (fecha IS NULL OR recibo IS NOT NULL)) THEN
      RETURN jsonb_build_object('error','recepcion_invalida'); END IF;
    IF recibo>clock_timestamp() OR fecha>(clock_timestamp() AT TIME ZONE zona)::date THEN
      RETURN jsonb_build_object('error','recepcion_futura'); END IF;
    objetivo:=part.id;
    excepcion:=coalesce((p_datos->>'sin_cupo')::boolean,false);
    IF excepcion AND (motivo IS NULL OR part.inscripcion_id IS NULL) THEN
      RETURN jsonb_build_object('error','justificacion_sin_cupo_requerida'); END IF;
    IF part.inscripcion_id IS NOT NULL THEN
      SELECT i.evento_id INTO evento FROM iglesia.inscripcion i WHERE i.id=part.inscripcion_id;
      PERFORM 1 FROM iglesia.evento e WHERE e.id=evento FOR UPDATE;
      IF EXISTS(SELECT 1 FROM iglesia.inscripcion i
        WHERE i.id=part.inscripcion_id AND i.cupo IN ('sin_asegurar','liberado')
          AND EXISTS(SELECT 1 FROM iglesia.evento e WHERE e.id=i.evento_id AND e.capacidad IS NOT NULL
          AND (SELECT count(*) FROM iglesia.inscripcion ocu WHERE ocu.evento_id=e.id
            AND ocu.estado='activa' AND (ocu.cupo='asegurado'
              OR (ocu.cupo='temporal' AND ocu.vence>clock_timestamp())))>=e.capacidad))
          AND NOT excepcion THEN
        RETURN jsonb_build_object('error','sin_cupo_requiere_excepcion'); END IF;
    END IF;
    anonimo:=coalesce((p_datos->>'tipo_pagador')='anonimo',false);
    pagador:=CASE WHEN p_datos->>'tipo_pagador'='integrante'
      THEN (p_datos->>'pagador_id')::bigint END;
    externo:=CASE WHEN p_datos->>'tipo_pagador'='externo'
      THEN nullif(btrim(coalesce(p_datos->>'pagador_externo','')),'') END;
    IF (anonimo::int+(pagador IS NOT NULL)::int+(externo IS NOT NULL)::int)<>1 OR
       (pagador IS NOT NULL AND NOT EXISTS(SELECT 1 FROM iglesia.persona WHERE id=pagador)) THEN
      RETURN jsonb_build_object('error','pagador_invalido'); END IF;
    INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,pagador_id,
      pagador_externo,anonimo,registrador_id,medio_id,tipo,monto,moneda,
      recepcion_original,efectivo,fecha_recepcion,precision_recepcion,registrado,correlacion,
      referencia,notas,motivo,origen)
    VALUES(fund.id,objetivo,beneficiario,pagador,externo,anonimo,actor.id,medio,'abono',monto,moneda,
      recibo,recibo,fecha,precision,clock_timestamp(),rel,
      nullif(p_datos->>'referencia',''),nullif(p_datos->>'notas',''),CASE WHEN excepcion THEN motivo END,'manual')
    RETURNING id INTO nuevo;
  ELSE
    IF motivo IS NULL THEN RETURN jsonb_build_object('error','motivo_requerido'); END IF;
    SELECT * INTO fuente FROM iglesia.movimiento WHERE id=(p_datos->>'origen_id')::bigint FOR UPDATE;
    IF NOT FOUND OR fuente.tipo NOT IN ('abono','traslado_entrada') THEN
      RETURN jsonb_build_object('error','movimiento_invalido'); END IF;
    IF fuente.precision_recepcion<>'EXACT' THEN
      RETURN jsonb_build_object('error','movimiento_historico_pendiente'); END IF;
    SELECT * INTO fund FROM iglesia.recaudo WHERE id=fuente.recaudo_id FOR UPDATE;
    IF fuente.participante_id IS NOT NULL THEN
      SELECT * INTO part FROM iglesia.participante WHERE id=fuente.participante_id FOR UPDATE;
    END IF;
    SELECT fuente.monto-coalesce(sum(m.monto),0) INTO disponible FROM iglesia.movimiento m
      WHERE m.origen_id=fuente.id AND m.tipo IN ('anulacion','devolucion','traslado_salida');
    IF p_accion IN ('anular','corregir') AND (fuente.tipo<>'abono' OR disponible<>fuente.monto) THEN
      RETURN jsonb_build_object('error','movimiento_ya_ajustado'); END IF;
    IF monto>disponible OR (p_accion IN ('anular','corregir') AND monto<>fuente.monto) THEN
      RETURN jsonb_build_object('error','excede_disponible'); END IF;
    IF p_accion='corregir' AND fuente.participante_id IS NOT NULL AND part.estado<>'activo' THEN
      RETURN jsonb_build_object('error','participante_inactivo'); END IF;
    IF p_accion='trasladar' THEN
      SELECT * INTO dest FROM iglesia.participante WHERE id=(p_datos->>'destino_id')::bigint FOR UPDATE;
      IF NOT FOUND OR dest.estado<>'activo' OR dest.id=part.id THEN
        RETURN jsonb_build_object('error','destino_invalido'); END IF;
      IF NOT EXISTS(SELECT 1 FROM iglesia.integrante WHERE id=dest.integrante_id AND estado='activo' AND NOT tratamiento_restringido) THEN
        RETURN jsonb_build_object('error','destino_inactivo'); END IF;
      IF EXISTS(SELECT 1 FROM iglesia.evento e WHERE e.recaudo_id=dest.recaudo_id)
        AND NOT EXISTS(SELECT 1 FROM iglesia.inscripcion i WHERE i.id=dest.inscripcion_id AND i.estado='activa') THEN
        RETURN jsonb_build_object('error','inscripcion_destino_requerida'); END IF;
      IF NOT EXISTS(SELECT 1 FROM iglesia.recaudo WHERE id=dest.recaudo_id AND estado='activo') THEN
        RETURN jsonb_build_object('error','recaudo_destino_inactivo'); END IF;
      IF dest.recaudo_id<>fund.id THEN
        PERFORM 1 FROM iglesia.recaudo WHERE id=dest.recaudo_id FOR UPDATE;
      END IF;
    END IF;
    -- Siempre conservar pago original y crear contramovimiento.
    INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,pagador_id,
      pagador_externo,anonimo,registrador_id,medio_id,tipo,monto,moneda,recepcion_original,
      efectivo,correlacion,origen_id,referencia,notas,motivo,origen)
    VALUES(fuente.recaudo_id,fuente.participante_id,fuente.beneficiario_id,fuente.pagador_id,
      fuente.pagador_externo,fuente.anonimo,actor.id,medio,
      CASE p_accion WHEN 'anular' THEN 'anulacion' WHEN 'corregir' THEN 'anulacion'
        WHEN 'devolver' THEN 'devolucion' ELSE 'traslado_salida' END,
      monto,moneda,fuente.recepcion_original,clock_timestamp(),rel,fuente.id,
      nullif(p_datos->>'referencia',''),nullif(p_datos->>'notas',''),motivo,'ajuste')
      RETURNING id INTO nuevo;
    IF p_accion='corregir' THEN
      recibo:=coalesce((p_datos->>'recepcion_original')::timestamptz,fuente.recepcion_original);
      IF recibo>clock_timestamp() THEN RETURN jsonb_build_object('error','recepcion_futura'); END IF;
      INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,pagador_id,
        pagador_externo,anonimo,registrador_id,medio_id,tipo,monto,moneda,recepcion_original,
        efectivo,correlacion,reemplaza_id,referencia,notas,motivo,origen)
      VALUES(fuente.recaudo_id,fuente.participante_id,fuente.beneficiario_id,fuente.pagador_id,
        fuente.pagador_externo,fuente.anonimo,actor.id,medio,'abono',
        coalesce((p_datos->>'nuevo_monto')::numeric,fuente.monto),moneda,recibo,recibo,rel,fuente.id,
        nullif(p_datos->>'referencia',''),nullif(p_datos->>'notas',''),motivo,'ajuste')
      RETURNING id INTO entrada;
    ELSIF p_accion='trasladar' THEN
      INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,pagador_id,
        pagador_externo,anonimo,registrador_id,medio_id,tipo,monto,moneda,recepcion_original,
        efectivo,correlacion,origen_id,referencia,notas,motivo,origen)
      VALUES(dest.recaudo_id,dest.id,dest.integrante_id,fuente.pagador_id,fuente.pagador_externo,
        fuente.anonimo,actor.id,medio,'traslado_entrada',monto,moneda,
        fuente.recepcion_original,clock_timestamp(),rel,fuente.id,
        nullif(p_datos->>'referencia',''),nullif(p_datos->>'notas',''),motivo,'ajuste')
      RETURNING id INTO entrada;
    END IF;
  END IF;
  INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,despues,motivo,origen,resultado,correlacion)
  VALUES(actor.id,actor.rol,'abonos',p_accion,'movimiento',nuevo::text,
    jsonb_build_object('recaudo_id',coalesce(fuente.recaudo_id,fund.id),
      'monto',monto,'relacionado',entrada,'origen',fuente.id),motivo,'web','exito',rel);
  RETURN jsonb_build_object('id',nuevo,'relacionado',entrada,'correlacion',rel);
END $$;

REVOKE ALL ON FUNCTION acceso.catalogos_abonos(text),acceso.operar_abono(text,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.catalogos_abonos(text),acceso.operar_abono(text,text,jsonb) TO abonos_app;
COMMIT;
