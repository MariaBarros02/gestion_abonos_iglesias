BEGIN;
SELECT pg_advisory_xact_lock(87102);

CREATE OR REPLACE FUNCTION acceso.listar_cuentas_tecnico_detalle(p_sesion text, p_limite int, p_offset int)
RETURNS TABLE (id bigint, nombre text, correo text, rol text, estado text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $$
    SELECT u.id, concat_ws(' ', p.nombres, p.apellidos), u.correo, u.rol, u.estado
    FROM iglesia.usuario u JOIN iglesia.persona p ON p.id = u.persona_id
    WHERE EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol = 'tecnico')
    ORDER BY u.id DESC LIMIT p_limite OFFSET p_offset
$$;

CREATE OR REPLACE FUNCTION acceso.pastoral_seleccionada(p_sesion text, p_cuenta bigint)
RETURNS TABLE (id bigint, correo text, estado text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $$
    SELECT u.id, u.correo, u.estado
    FROM iglesia.usuario u
    WHERE u.id = p_cuenta AND u.rol = 'pastoral'
      AND EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol = 'tecnico')
$$;

CREATE OR REPLACE FUNCTION acceso.accion_pastoral_tecnica(
    p_sesion text, p_cuenta bigint, p_accion text, p_motivo text, p_hash_token text, p_ttl int, p_correo text
)
RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $$
DECLARE
    actor record;
    objetivo record;
    siguiente text;
BEGIN
    PERFORM pg_advisory_xact_lock(87106);
    SELECT * INTO actor FROM acceso.actor_operativo(p_sesion, ARRAY['tecnico']);
    IF NOT FOUND THEN RETURN 'denegado'; END IF;
    IF nullif(btrim(p_motivo), '') IS NULL THEN RETURN 'motivo_requerido'; END IF;

    SELECT u.id, u.correo, u.estado INTO objetivo
    FROM iglesia.usuario u WHERE u.id = p_cuenta AND u.rol = 'pastoral' FOR UPDATE;
    IF NOT FOUND OR objetivo.correo IS DISTINCT FROM p_correo THEN RETURN 'pastoral_no_recuperable'; END IF;

    IF p_accion = 'recuperar' AND length(p_hash_token) = 64 AND p_ttl BETWEEN 1 AND 604800 THEN
        siguiente := 'pendiente';
        UPDATE iglesia.usuario SET estado = siguiente, hash_clave = NULL WHERE id = p_cuenta;
    ELSIF p_accion = 'desactivar' AND objetivo.estado <> 'desactivado' THEN
        siguiente := 'desactivado';
        UPDATE iglesia.usuario SET estado = siguiente WHERE id = p_cuenta;
    ELSE RETURN 'opcion_no_disponible';
    END IF;

    UPDATE iglesia.sesion SET revocada = clock_timestamp()
    WHERE usuario_id = p_cuenta AND revocada IS NULL;
    UPDATE iglesia.token_cuenta SET revocado = clock_timestamp()
    WHERE usuario_id = p_cuenta AND usado IS NULL AND revocado IS NULL;
    IF p_accion = 'recuperar' THEN
        INSERT INTO iglesia.token_cuenta(usuario_id, hash_token, finalidad, vence)
        VALUES (p_cuenta, p_hash_token, 'activar', clock_timestamp() + make_interval(secs => p_ttl));
    END IF;
    INSERT INTO iglesia.auditoria(actor_id, rol, modulo, accion, entidad, entidad_id, antes, despues, motivo, origen, resultado, correlacion)
    VALUES (actor.id, actor.rol, 'tecnico', p_accion || '_pastoral', 'usuario', p_cuenta::text,
        jsonb_build_object('estado', objetivo.estado), jsonb_build_object('estado', siguiente), p_motivo,
        'web', 'exito', gen_random_uuid());
    RETURN 'ok';
END
$$;

REVOKE ALL ON FUNCTION acceso.listar_cuentas_tecnico_detalle(text, int, int),
    acceso.pastoral_seleccionada(text, bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.listar_cuentas_tecnico_detalle(text, int, int),
    acceso.pastoral_seleccionada(text, bigint) TO abonos_app;
COMMIT;
