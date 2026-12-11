BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Lectura financiera: nunca conceder SELECT directo sobre el libro inmutable.
CREATE OR REPLACE FUNCTION acceso.listar_movimientos_abonos(p_huella text, p_limite integer DEFAULT 30, p_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; resultado jsonb;
BEGIN
  SELECT * INTO actor FROM acceso.sesion_activa(p_huella);
  IF NOT FOUND OR actor.rol NOT IN ('pastoral','operador') THEN
    RAISE EXCEPTION 'acceso_denegado' USING ERRCODE='42501';
  END IF;
  IF p_limite NOT BETWEEN 1 AND 100 OR p_offset < 0 THEN
    RAISE EXCEPTION 'paginacion_invalida' USING ERRCODE='22023';
  END IF;
  SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.registrado DESC, t.id DESC),'[]'::jsonb)
    INTO resultado FROM (
    SELECT m.id,m.recaudo_id,r.nombre AS recaudo,
      m.beneficiario_id,
      CASE WHEN p.id IS NOT NULL THEN concat_ws(' ',p.nombres,p.apellidos) ELSE NULL END AS beneficiario,
      m.tipo,m.monto,m.moneda,m.fecha_recepcion,m.precision_recepcion,
      m.recepcion_original,m.registrado,m.referencia,m.origen,m.origen_id,m.reemplaza_id
    FROM iglesia.movimiento m
    JOIN iglesia.recaudo r ON r.id=m.recaudo_id
    LEFT JOIN iglesia.persona p ON p.id=m.beneficiario_id
    ORDER BY m.registrado DESC,m.id DESC LIMIT p_limite OFFSET p_offset
  ) t;
  RETURN resultado;
END $$;

REVOKE ALL ON FUNCTION acceso.listar_movimientos_abonos(text,integer,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.listar_movimientos_abonos(text,integer,integer) TO abonos_app;
COMMIT;
