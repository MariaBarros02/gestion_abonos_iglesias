BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Los ajustes de recepciones sin hora conservan DATE_ONLY. Nunca se fabrica
-- un instante de cobro ni se incluye el ajuste en los saldos de hora exacta.
ALTER TABLE iglesia.movimiento DROP CONSTRAINT movimiento_precision_recepcion;
ALTER TABLE iglesia.movimiento ADD CONSTRAINT movimiento_precision_recepcion CHECK (
  (precision_recepcion='EXACT' AND recepcion_original IS NOT NULL AND efectivo IS NOT NULL)
  OR (precision_recepcion='DATE_ONLY' AND fecha_recepcion IS NOT NULL AND zona_recepcion IS NOT NULL
    AND recepcion_original IS NULL AND efectivo IS NULL)
);

-- Las operaciones históricas afectan el pendiente por conciliar con su signo,
-- sin convertirse por error en un pago/apunte de hora exacta.
CREATE OR REPLACE VIEW iglesia.saldo_participante AS
WITH totales AS (
  SELECT p.id,p.recaudo_id,p.integrante_id,p.estado,p.compromiso,p.precio_adquirido,
    coalesce(sum(CASE WHEN m.tipo IN ('abono','traslado_entrada') THEN m.monto ELSE -m.monto END)
      FILTER (WHERE m.precision_recepcion='EXACT'),0) AS abonado,
    coalesce(sum(CASE WHEN m.tipo IN ('abono','traslado_entrada') THEN m.monto ELSE -m.monto END)
      FILTER (WHERE m.precision_recepcion='DATE_ONLY'),0) AS importe_por_conciliar
  FROM iglesia.participante p LEFT JOIN iglesia.movimiento m ON m.participante_id=p.id
  GROUP BY p.id
)
SELECT id,recaudo_id,integrante_id,estado,compromiso,precio_adquirido,abonado,
  CASE WHEN compromiso IS NULL THEN 0 ELSE greatest(0,
    CASE WHEN estado='cancelado' THEN 0 ELSE compromiso END-abonado) END AS pendiente,
  CASE WHEN compromiso IS NULL OR estado='cancelado' THEN 0
    ELSE greatest(0,abonado-compromiso) END AS excedente,
  importe_por_conciliar
FROM totales;

CREATE OR REPLACE VIEW iglesia.recepcion_caja AS
SELECT m.id AS movimiento_id,m.recaudo_id,m.moneda,
  coalesce(m.fecha_recepcion,(m.recepcion_original AT TIME ZONE coalesce(
    (SELECT i.zona_horaria FROM iglesia.instancia i WHERE i.id=1),'UTC'))::date) AS fecha_recepcion,
  m.recepcion_original,m.precision_recepcion,m.registrado,
  CASE WHEN m.tipo='abono' THEN m.monto
       WHEN m.tipo IN ('anulacion','devolucion') THEN -m.monto ELSE 0 END AS importe_caja,
  CASE WHEN m.precision_recepcion='DATE_ONLY' THEN
    CASE WHEN m.tipo IN ('abono','traslado_entrada') THEN m.monto ELSE -m.monto END
    ELSE 0 END AS importe_por_conciliar,
  CASE WHEN m.precision_recepcion='DATE_ONLY' THEN 'PENDING_REVIEW' ELSE 'RESOLVED' END AS estado_conciliacion,
  r.version_precio_id,r.resuelta AS evidencia_resuelta
FROM iglesia.movimiento m LEFT JOIN iglesia.resolucion_recepcion r ON r.movimiento_id=m.id;

-- Mismos controles de roles, trazabilidad, límites y bloqueos que la función
-- anterior; solo cambia la propagación de precisión a los contramovimientos.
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
      efectivo,precision_recepcion,fecha_recepcion,correlacion,origen_id,referencia,notas,motivo,origen)
    VALUES(fuente.recaudo_id,fuente.participante_id,fuente.beneficiario_id,fuente.pagador_id,
      fuente.pagador_externo,fuente.anonimo,actor.id,medio,
      CASE p_accion WHEN 'anular' THEN 'anulacion' WHEN 'corregir' THEN 'anulacion'
        WHEN 'devolver' THEN 'devolucion' ELSE 'traslado_salida' END,
      monto,moneda,fuente.recepcion_original,CASE WHEN fuente.precision_recepcion='DATE_ONLY' THEN NULL ELSE clock_timestamp() END,
      fuente.precision_recepcion,CASE WHEN fuente.precision_recepcion='DATE_ONLY' THEN fuente.fecha_recepcion ELSE NULL END,rel,fuente.id,
      nullif(p_datos->>'referencia',''),nullif(p_datos->>'notas',''),motivo,'ajuste')
      RETURNING id INTO nuevo;
    IF p_accion='corregir' THEN
      recibo:=CASE WHEN fuente.precision_recepcion='DATE_ONLY' THEN NULL
        ELSE coalesce((p_datos->>'recepcion_original')::timestamptz,fuente.recepcion_original) END;
      IF recibo>clock_timestamp() THEN RETURN jsonb_build_object('error','recepcion_futura'); END IF;
      INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,pagador_id,
        pagador_externo,anonimo,registrador_id,medio_id,tipo,monto,moneda,recepcion_original,
        efectivo,precision_recepcion,fecha_recepcion,correlacion,reemplaza_id,referencia,notas,motivo,origen)
      VALUES(fuente.recaudo_id,fuente.participante_id,fuente.beneficiario_id,fuente.pagador_id,
        fuente.pagador_externo,fuente.anonimo,actor.id,medio,'abono',
        coalesce((p_datos->>'nuevo_monto')::numeric,fuente.monto),moneda,recibo,recibo,
        fuente.precision_recepcion,CASE WHEN fuente.precision_recepcion='DATE_ONLY' THEN fuente.fecha_recepcion ELSE NULL END,
        rel,fuente.id,
        nullif(p_datos->>'referencia',''),nullif(p_datos->>'notas',''),motivo,'ajuste')
      RETURNING id INTO entrada;
    ELSIF p_accion='trasladar' THEN
      INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,pagador_id,
        pagador_externo,anonimo,registrador_id,medio_id,tipo,monto,moneda,recepcion_original,
        efectivo,precision_recepcion,fecha_recepcion,correlacion,origen_id,referencia,notas,motivo,origen)
      VALUES(dest.recaudo_id,dest.id,dest.integrante_id,fuente.pagador_id,fuente.pagador_externo,
        fuente.anonimo,actor.id,medio,'traslado_entrada',monto,moneda,
        fuente.recepcion_original,CASE WHEN fuente.precision_recepcion='DATE_ONLY' THEN NULL ELSE clock_timestamp() END,
        fuente.precision_recepcion,CASE WHEN fuente.precision_recepcion='DATE_ONLY' THEN fuente.fecha_recepcion ELSE NULL END,
        rel,fuente.id,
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


COMMIT;
