BEGIN;
SELECT pg_advisory_xact_lock(87102);

CREATE OR REPLACE FUNCTION acceso.filtrar_auditoria(
    p_sesion text, p_desde date, p_hasta date, p_usuario text, p_accion text, p_origen text,
    p_zona text, p_limite int, p_offset int
)
RETURNS TABLE (
    id bigint, actor_id bigint, rol text, fecha timestamptz, modulo text, accion text,
    entidad text, entidad_id text, antes jsonb, despues jsonb, motivo text, origen text,
    resultado text, correlacion uuid, actor_nombre text
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $$
    SELECT a.*, nullif(concat_ws(' ', p.nombres, p.apellidos), '') AS actor_nombre
    FROM iglesia.auditoria a
    LEFT JOIN iglesia.usuario u ON u.id = a.actor_id
    LEFT JOIN iglesia.persona p ON p.id = u.persona_id
    WHERE EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol = 'pastoral')
      AND (p_desde IS NULL OR a.fecha >= (p_desde::timestamp AT TIME ZONE p_zona))
      AND (p_hasta IS NULL OR a.fecha < ((p_hasta + 1)::timestamp AT TIME ZONE p_zona))
      AND (p_usuario = '' OR strpos(lower(concat_ws(' ', p.nombres, p.apellidos,
           p.documento, u.correo, a.actor_id::text, a.rol)), lower(p_usuario)) > 0)
      AND (p_accion = '' OR a.accion = p_accion)
      AND (p_origen = '' OR strpos(lower(a.origen), lower(p_origen)) > 0)
    ORDER BY a.fecha DESC, a.id DESC
    LIMIT p_limite OFFSET p_offset
$$;

CREATE OR REPLACE FUNCTION acceso.acciones_auditoria(p_sesion text)
RETURNS TABLE (accion text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $$
    SELECT DISTINCT a.accion FROM iglesia.auditoria a
    WHERE EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol = 'pastoral')
    ORDER BY a.accion
$$;

REVOKE ALL ON FUNCTION acceso.filtrar_auditoria(text, date, date, text, text, text, text, int, int),
    acceso.acciones_auditoria(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.filtrar_auditoria(text, date, date, text, text, text, text, int, int),
    acceso.acciones_auditoria(text) TO abonos_app;
COMMIT;
