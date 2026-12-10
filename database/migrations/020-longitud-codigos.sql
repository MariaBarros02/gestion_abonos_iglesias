BEGIN;
SELECT pg_advisory_xact_lock(87102);

ALTER TABLE iglesia.codigo DROP CONSTRAINT IF EXISTS codigo_codigo_visible_check;
ALTER TABLE iglesia.codigo ADD CONSTRAINT codigo_codigo_visible_check
    CHECK (codigo_visible ~ '^[A-Z0-9]{6,32}$');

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
    IF p_codigo IS NULL OR p_codigo !~ '^[A-Z0-9]{6,32}$' THEN RETURN -3; END IF;
    codigo_id := acceso.crear_codigo(p_sesion, p_evento, p_hash, p_inicio, p_fin, p_limite);
    IF codigo_id > 0 THEN
        UPDATE iglesia.codigo SET codigo_visible = p_codigo WHERE id = codigo_id;
    END IF;
    RETURN codigo_id;
END
$$;
COMMIT;
