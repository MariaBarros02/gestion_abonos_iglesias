BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Pending requests do not expire. Remove the obsolete calculation endpoint.
DROP FUNCTION IF EXISTS acceso.revisar_retencion_menores(text, int, int, text);

COMMIT;
