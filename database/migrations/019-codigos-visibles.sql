BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- The hash remains the lookup key. Only the Pastoral listing function exposes
-- the original share code; the application role has no direct table access.
ALTER TABLE iglesia.codigo ADD COLUMN IF NOT EXISTS codigo_visible text
    CHECK (codigo_visible ~ '^[A-Z0-9]{32}$');

CREATE OR REPLACE FUNCTION acceso.crear_codigo_visible(
    p_sesion text, p_evento bigint, p_hash text, p_codigo text,
    p_inicio timestamptz, p_fin timestamptz, p_limite int
)
RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $$
DECLARE
    codigo_id bigint;
BEGIN
    IF p_codigo IS NULL OR p_codigo !~ '^[A-Z0-9]{32}$' THEN RETURN -3; END IF;
    codigo_id := acceso.crear_codigo(p_sesion, p_evento, p_hash, p_inicio, p_fin, p_limite);
    IF codigo_id > 0 THEN
        UPDATE iglesia.codigo SET codigo_visible = p_codigo WHERE id = codigo_id;
    END IF;
    RETURN codigo_id;
END
$$;

CREATE OR REPLACE FUNCTION acceso.listar_codigos_visibles(p_sesion text, p_limite int, p_offset int)
RETURNS TABLE (id bigint, evento_id bigint, evento text, inicio timestamptz, fin timestamptz,
    limite int, usos int, revocado timestamptz, codigo text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $$
    SELECT c.id, e.id, e.nombre, c.inicio, c.fin, c.limite, c.usos, c.revocado, c.codigo_visible
    FROM iglesia.codigo c LEFT JOIN iglesia.evento e ON e.id = c.evento_id
    WHERE EXISTS (SELECT 1 FROM acceso.sesion_activa(p_sesion) s WHERE s.rol = 'pastoral')
    ORDER BY c.id DESC LIMIT p_limite OFFSET p_offset
$$;

REVOKE ALL ON FUNCTION acceso.crear_codigo_visible(text, bigint, text, text, timestamptz, timestamptz, int),
    acceso.listar_codigos_visibles(text, int, int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.crear_codigo_visible(text, bigint, text, text, timestamptz, timestamptz, int),
    acceso.listar_codigos_visibles(text, int, int) TO abonos_app;
REVOKE EXECUTE ON FUNCTION acceso.crear_codigo(text, bigint, text, timestamptz, timestamptz, int),
    acceso.listar_codigos(text, int, int) FROM abonos_app;
COMMIT;
