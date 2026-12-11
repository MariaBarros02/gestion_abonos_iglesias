BEGIN;
SELECT pg_advisory_xact_lock(87102);
-- Amplía el mismo contrato público con la descripción del recaudo asociado.
-- No expone saldos ni datos personales.
CREATE OR REPLACE FUNCTION acceso.evento_autonomo(p_id bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT jsonb_build_object(
    'id',e.id,'nombre',e.nombre,'descripcion',e.descripcion,
    'tiene_imagen',e.imagen IS NOT NULL,
    'inicio',e.inicio,'fin',e.fin,
    'inscripcion_inicio',e.inscripcion_inicio,'inscripcion_fin',e.inscripcion_fin,
    'recaudo',r.nombre,'recaudo_descripcion',r.descripcion,'precio',r.precio,
    'reserva',(SELECT jsonb_build_object('modalidad',p.modalidad,'minimo',p.minimo,'horas',p.horas)
      FROM iglesia.politica_reserva p WHERE p.evento_id=e.id
      ORDER BY p.vigente_desde DESC,p.id DESC LIMIT 1),
    'tipos_documento',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',d.id,'nombre',d.nombre)
      ORDER BY d.nombre),'[]'::jsonb) FROM iglesia.tipo_documento d WHERE d.activo))
  FROM iglesia.evento e LEFT JOIN iglesia.recaudo r ON r.id=e.recaudo_id
  WHERE e.id=p_id AND e.estado='activo' AND e.publico AND e.publicado AND e.autoinscripcion
    AND e.fin>statement_timestamp()
$$;
COMMIT;
