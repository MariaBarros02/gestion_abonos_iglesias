BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Recuperar una vista previa de un mismo archivo sin confirmar ni duplicar
-- el lote. Sólo el usuario propietario puede verla; las confirmadas quedan
-- bloqueadas contra reinserción por la misma huella SHA-256.
CREATE OR REPLACE FUNCTION acceso.recuperar_vista_previa_importacion(
  p_sesion text, p_tipo text, p_sha text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT jsonb_build_object(
    'id', l.id, 'tipo', l.tipo,
    'filas', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'numero', lf.numero, 'datos', lf.datos, 'errores', lf.errores,
        'advertencias', lf.advertencias, 'justificacion', lf.justificacion
      ) ORDER BY lf.numero),'[]'::jsonb)
      FROM iglesia.lote_fila lf WHERE lf.lote_id = l.id
    ),
    'errores', (
      SELECT coalesce(sum(jsonb_array_length(coalesce(lf.errores,'[]'::jsonb))),0)::int
      FROM iglesia.lote_fila lf WHERE lf.lote_id = l.id
    ),
    'advertencias', (
      SELECT coalesce(sum(jsonb_array_length(coalesce(lf.advertencias,'[]'::jsonb))),0)::int
      FROM iglesia.lote_fila lf WHERE lf.lote_id = l.id
    )
  )
  FROM iglesia.lote l
  JOIN acceso.actor_operativo(p_sesion,ARRAY['pastoral','operador']) a ON a.id=l.usuario_id
  WHERE l.sha256=p_sha AND l.tipo=p_tipo AND l.estado='previo'
  LIMIT 1
$$;

REVOKE ALL ON FUNCTION acceso.recuperar_vista_previa_importacion(text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.recuperar_vista_previa_importacion(text,text,text) TO abonos_app;
COMMIT;
