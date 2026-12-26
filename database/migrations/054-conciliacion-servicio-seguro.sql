BEGIN;
SELECT pg_advisory_xact_lock(87102);
-- Acceso mínimo a mantenimiento financiero sin exponer esquema iglesia.
CREATE OR REPLACE FUNCTION acceso.conciliar_adquisiciones_escalonadas_seguro()
RETURNS integer LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT iglesia.conciliar_adquisiciones_escalonadas()
$$;
REVOKE ALL ON FUNCTION acceso.conciliar_adquisiciones_escalonadas_seguro() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.conciliar_adquisiciones_escalonadas_seguro() TO abonos_app;
COMMIT;
