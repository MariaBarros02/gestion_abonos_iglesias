BEGIN;
SELECT pg_advisory_xact_lock(87102);

CREATE OR REPLACE FUNCTION acceso.listar_cuentas_tecnico(p_sesion text, p_limite int, p_offset int)
RETURNS TABLE (id bigint, nombre text, rol text, estado text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $$
    SELECT u.id, concat_ws(' ', p.nombres, p.apellidos), u.rol, u.estado
    FROM iglesia.usuario u
    JOIN iglesia.persona p ON p.id = u.persona_id
    WHERE EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol = 'tecnico')
    ORDER BY u.id DESC LIMIT p_limite OFFSET p_offset
$$;

REVOKE ALL ON FUNCTION acceso.listar_cuentas_tecnico(text, int, int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.listar_cuentas_tecnico(text, int, int) TO abonos_app;
COMMIT;
