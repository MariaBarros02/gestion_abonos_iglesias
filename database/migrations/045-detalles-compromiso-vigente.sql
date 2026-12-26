BEGIN;
SELECT pg_advisory_xact_lock(87102);
-- Los detalles comparten la misma vista central de saldos.
CREATE OR REPLACE FUNCTION acceso.detalle_evento(p_sesion text,p_evento bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT jsonb_build_object(
    'politica', (SELECT to_jsonb(p) FROM iglesia.politica_reserva p WHERE p.evento_id=e.id
                 ORDER BY p.vigente_desde DESC,p.id DESC LIMIT 1),
    'elegibles', (SELECT coalesce(jsonb_agg(x.integrante_id),'[]'::jsonb)
                  FROM iglesia.evento_elegible x WHERE x.evento_id=e.id),
    'inscripciones', (SELECT coalesce(jsonb_agg(
      jsonb_build_object(
        'id',i.id,'integrante_id',i.integrante_id,
        'nombre',concat_ws(' ',pe.nombres,pe.apellidos),'documento',pe.documento,
        'estado',i.estado,
        'cupo',CASE WHEN i.cupo='temporal' AND i.vence<=statement_timestamp()
          THEN 'liberado' ELSE i.cupo END,
        'vence',i.vence,
        'abonado',coalesce(sp.abonado,0),
        'compromiso',coalesce(sp.compromiso,
          CASE WHEN r.modalidad='fijo' THEN r.precio END),
        'pendiente',CASE WHEN sp.compromiso IS NOT NULL
          OR (r.modalidad='fijo' AND r.precio IS NOT NULL)
          THEN greatest(0,coalesce(sp.compromiso,r.precio)-coalesce(sp.abonado,0))
          ELSE NULL END,
        'importe_por_conciliar',coalesce(sp.importe_por_conciliar,0)
      ) ORDER BY i.id DESC),'[]'::jsonb)
      FROM iglesia.inscripcion i
      JOIN iglesia.persona pe ON pe.id=i.integrante_id
      LEFT JOIN iglesia.participante pa ON pa.inscripcion_id=i.id
      LEFT JOIN iglesia.saldo_participante sp ON sp.id=pa.id
      WHERE i.evento_id=e.id))
  FROM iglesia.evento e
  LEFT JOIN iglesia.recaudo r ON r.id=e.recaudo_id
  WHERE e.id=p_evento
    AND EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol='pastoral')
$$;
CREATE OR REPLACE FUNCTION acceso.detalle_recaudo_gestion(p_sesion text,p_id bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT to_jsonb(r) || jsonb_build_object(
    'objetivo',coalesce((SELECT to_jsonb(o) || jsonb_build_object('elegibles',
      (SELECT coalesce(jsonb_agg(x.integrante_id ORDER BY x.integrante_id),'[]'::jsonb)
       FROM iglesia.recaudo_elegible x WHERE x.recaudo_id=r.id))
       FROM iglesia.recaudo_objetivo o WHERE o.recaudo_id=r.id),'{}'::jsonb),
    'participantes', (SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,
       'integrante_id',p.integrante_id,'nombre',concat_ws(' ',i.nombres,i.apellidos),
       'compromiso',sp.compromiso,'precio_adquirido',p.precio_adquirido,'estado',p.estado)
       ORDER BY p.id),'[]'::jsonb) FROM iglesia.participante p
       JOIN iglesia.persona i ON i.id=p.integrante_id LEFT JOIN iglesia.saldo_participante sp ON sp.id=p.id WHERE p.recaudo_id=r.id),
    'etapas',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'nombre',e.nombre,
       'inicio',lower(v.periodo),'fin',upper(v.periodo),'precio',v.precio)
       ORDER BY lower(v.periodo)),'[]'::jsonb) FROM iglesia.etapa e
       JOIN iglesia.etapa_version v ON v.etapa_id=e.id AND v.version_vigencia @> clock_timestamp()
       WHERE e.recaudo_id=r.id))
  FROM iglesia.recaudo r WHERE r.id=p_id
    AND EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol='pastoral')
$$;
COMMIT;
