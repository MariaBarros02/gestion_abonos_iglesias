BEGIN;
SELECT pg_advisory_xact_lock(87102);

CREATE OR REPLACE FUNCTION acceso.validar_solicitud_menor(p_sesion text, p_consentimiento bigint, p_datos jsonb)
RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $$
DECLARE
    actor record;
    solicitud iglesia.consentimiento%ROWTYPE;
    persona bigint;
    resultado text := p_datos->>'resultado';
    motivo text := nullif(btrim(p_datos->>'motivo_rechazo'), '');
    representacion boolean := coalesce((p_datos->>'comprobada_representacion')::boolean, false);
    autorizacion boolean := coalesce((p_datos->>'comprobada_autorizacion')::boolean, false);
BEGIN
    SELECT * INTO actor FROM acceso.actor_operativo(p_sesion, ARRAY['pastoral','operador']);
    IF NOT FOUND THEN RETURN 'denegado'; END IF;
    SELECT c.* INTO solicitud FROM iglesia.consentimiento c WHERE c.id = p_consentimiento;
    IF NOT FOUND THEN RETURN 'inexistente'; END IF;
    SELECT i.id INTO persona FROM iglesia.integrante i
    WHERE i.id = solicitud.integrante_id AND i.estado = 'pendiente' AND NOT i.tratamiento_restringido
    FOR UPDATE;
    IF NOT FOUND OR solicitud.estado <> 'aceptado' OR solicitud.representante_documento IS NULL
        OR p_consentimiento IS DISTINCT FROM (
            SELECT c.id FROM iglesia.consentimiento c WHERE c.integrante_id = persona ORDER BY c.id DESC LIMIT 1
        )
        OR EXISTS (SELECT 1 FROM iglesia.validacion_menor WHERE consentimiento_id = p_consentimiento)
    THEN RETURN 'no_pendiente'; END IF;

    IF resultado NOT IN ('aprobado', 'rechazado') OR (resultado = 'aprobado' AND (NOT representacion OR NOT autorizacion))
        OR (resultado = 'rechazado' AND motivo IS NULL) THEN RETURN 'evidencia_incompleta'; END IF;

    INSERT INTO iglesia.validacion_menor(consentimiento_id, responsable_id, resultado, evidencia, tipo_evidencia,
        medio, constancia_escucha, motivo_rechazo, comprobada_representacion, comprobada_autorizacion)
    VALUES (p_consentimiento, actor.id, resultado,
        CASE WHEN resultado = 'aprobado' THEN 'Representación y autorización informada verificadas por el responsable.' ELSE motivo END,
        NULL, NULL, NULL, motivo, representacion, autorizacion);
    IF resultado = 'aprobado' THEN
        UPDATE iglesia.integrante SET estado = 'activo' WHERE id = persona;
    END IF;
    INSERT INTO iglesia.auditoria(actor_id, rol, modulo, accion, entidad, entidad_id, despues, origen, resultado, correlacion)
    VALUES (actor.id, actor.rol, 'integrantes', 'validar_solicitud_menor', 'integrante', persona::text,
        jsonb_build_object('solicitud_id', p_consentimiento, 'resultado', resultado), 'web', 'exito', gen_random_uuid());
    RETURN 'ok';
END
$$;
COMMIT;
