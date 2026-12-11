BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Búsqueda global con conteo y paginación reales. No modifica el libro contable.
-- Conserva la función listar_movimientos_abonos de versiones anteriores.
CREATE OR REPLACE FUNCTION acceso.buscar_movimientos_abonos(
  p_huella text, p_limite integer DEFAULT 100, p_offset integer DEFAULT 0, p_busqueda text DEFAULT '')
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; resultado jsonb; busqueda text;
BEGIN
  SELECT * INTO actor FROM acceso.sesion_activa(p_huella);
  IF NOT FOUND OR actor.rol NOT IN ('pastoral','operador') THEN
    RAISE EXCEPTION 'acceso_denegado' USING ERRCODE='42501';
  END IF;
  IF p_limite NOT BETWEEN 1 AND 100 OR p_offset<0 OR length(coalesce(p_busqueda,''))>200 THEN
    RAISE EXCEPTION 'paginacion_o_busqueda_invalida' USING ERRCODE='22023';
  END IF;
  busqueda:=translate(lower(btrim(coalesce(p_busqueda,''))),'áéíóúüñ','aeiouun');
  WITH filtrados AS (
    SELECT m.id,m.recaudo_id,r.nombre AS recaudo,r.descripcion AS recaudo_descripcion,
      m.beneficiario_id,m.participante_id,
      CASE WHEN p.id IS NOT NULL THEN concat_ws(' ',p.nombres,p.apellidos) ELSE NULL END AS beneficiario,
      m.tipo,m.monto,m.moneda,
      coalesce(m.fecha_recepcion,(m.recepcion_original AT TIME ZONE coalesce(
        (SELECT i.zona_horaria FROM iglesia.instancia i WHERE i.id=1),'America/Bogota'))::date) AS fecha_recepcion,
      m.precision_recepcion,
      m.recepcion_original,m.registrado,m.referencia,m.origen,m.origen_id,m.reemplaza_id
    FROM iglesia.movimiento m
    JOIN iglesia.recaudo r ON r.id=m.recaudo_id
    LEFT JOIN iglesia.persona p ON p.id=m.beneficiario_id
    WHERE busqueda='' OR
      translate(lower(concat_ws(' ',p.nombres,p.apellidos)),'áéíóúüñ','aeiouun') LIKE '%'||busqueda||'%' OR
      translate(lower(r.nombre),'áéíóúüñ','aeiouun') LIKE '%'||busqueda||'%' OR
      translate(lower(coalesce(r.descripcion,'')),'áéíóúüñ','aeiouun') LIKE '%'||busqueda||'%' OR
      translate(lower(CASE
        WHEN m.tipo='abono' AND m.reemplaza_id IS NOT NULL THEN 'abono corregido ajuste'
        WHEN m.tipo='anulacion' THEN 'anulacion'
        WHEN m.tipo='devolucion' THEN 'devolucion'
        WHEN m.tipo IN ('traslado_entrada','traslado_salida') THEN 'traslado '||replace(m.tipo,'traslado_','')
        ELSE replace(m.tipo,'_',' ') END),'áéíóúüñ','aeiouun') LIKE '%'||busqueda||'%' OR
      coalesce(m.fecha_recepcion::text,
        (m.recepcion_original AT TIME ZONE coalesce(
          (SELECT i.zona_horaria FROM iglesia.instancia i WHERE i.id=1),'America/Bogota'))::date::text,'')
          LIKE '%'||busqueda||'%' OR
      to_char(coalesce(m.fecha_recepcion,(m.recepcion_original AT TIME ZONE coalesce(
        (SELECT i.zona_horaria FROM iglesia.instancia i WHERE i.id=1),'America/Bogota'))::date),
        'DD/MM/YYYY') LIKE '%'||busqueda||'%' OR
      m.registrado::date::text LIKE '%'||busqueda||'%' OR
      to_char(m.registrado AT TIME ZONE coalesce(
        (SELECT i.zona_horaria FROM iglesia.instancia i WHERE i.id=1),'America/Bogota'),
        'DD/MM/YYYY HH24:MI') LIKE '%'||busqueda||'%' OR
      (p_busqueda ~ '^[0-9.,[:space:]$cCoOpP]+$'
        AND regexp_replace(p_busqueda,'[^0-9]','','g')<>''
        AND regexp_replace(m.monto::text,'[^0-9]','','g') LIKE
          '%'||regexp_replace(p_busqueda,'[^0-9]','','g')||'%')
  )
  SELECT jsonb_build_object(
    'total',(SELECT count(*) FROM filtrados),
    'items',coalesce((SELECT jsonb_agg(to_jsonb(pagina) ORDER BY pagina.registrado DESC,pagina.id DESC)
      FROM (SELECT * FROM filtrados ORDER BY registrado DESC,id DESC
            LIMIT p_limite OFFSET p_offset) pagina),'[]'::jsonb))
  INTO resultado;
  RETURN resultado;
END $$;

REVOKE ALL ON FUNCTION acceso.buscar_movimientos_abonos(text,integer,integer,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.buscar_movimientos_abonos(text,integer,integer,text) TO abonos_app;
COMMIT;
