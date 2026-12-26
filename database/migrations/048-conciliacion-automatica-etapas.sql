BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Adquisición automática cuando el dinero EXACT ya recibido cubre el precio
-- de una etapa posterior (por ejemplo, reducción) sin nuevo movimiento.
-- Revisa etapas históricas a la hora de arranque si el servicio estuvo apagado.
-- Idempotente: solo participantes activos sin precio previamente adquirido.
CREATE OR REPLACE FUNCTION iglesia.conciliar_adquisiciones_escalonadas()
RETURNS integer LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE candidato record; actualizados integer:=0;
BEGIN
 IF NOT pg_try_advisory_xact_lock(87105) THEN RETURN 0; END IF;
 FOR candidato IN
   SELECT p.id,p.recaudo_id,ap.precio,ap.inicio
   FROM iglesia.participante p
   JOIN iglesia.recaudo r ON r.id=p.recaudo_id AND r.modalidad='escalonado'
   JOIN LATERAL (
     SELECT v.precio,lower(v.periodo) AS inicio
     FROM iglesia.etapa_version v
     WHERE v.recaudo_id=p.recaudo_id
       AND v.version_vigencia @> statement_timestamp()
       AND lower(v.periodo) <= statement_timestamp()
       AND (
         SELECT coalesce(sum(CASE
             WHEN m.tipo IN ('abono','traslado_entrada') THEN m.monto
             ELSE -m.monto END),0)
         FROM iglesia.movimiento m
         WHERE m.participante_id=p.id
           AND m.precision_recepcion='EXACT'
           AND (CASE WHEN m.tipo='abono' THEN m.recepcion_original ELSE m.efectivo END)
              <= lower(v.periodo)
       ) >= v.precio
       -- La devolución o corrección posterior puede haber roto la cobertura.
       AND (
         SELECT coalesce(sum(CASE
           WHEN m.tipo IN ('abono','traslado_entrada') THEN m.monto ELSE -m.monto END),0)
         FROM iglesia.movimiento m
         WHERE m.participante_id=p.id AND m.precision_recepcion='EXACT'
       ) >= v.precio
     ORDER BY lower(v.periodo),v.id
     LIMIT 1
   ) ap ON true
   WHERE p.estado='activo' AND p.precio_adquirido IS NULL
   ORDER BY p.id
   FOR UPDATE OF p SKIP LOCKED
 LOOP
   UPDATE iglesia.participante
   SET precio_adquirido=candidato.precio,compromiso=candidato.precio,
       adquirido_en=candidato.inicio
   WHERE id=candidato.id AND precio_adquirido IS NULL;
   IF FOUND THEN
     INSERT INTO iglesia.precio_historial(participante_id,efectivo,precio,
       asegurado,causa,correlacion)
     VALUES(candidato.id,candidato.inicio,candidato.precio,true,
       'Precio adquirido al comenzar nueva etapa cubierta por abonos válidos',
       gen_random_uuid());
     actualizados:=actualizados+1;
   END IF;
 END LOOP;
 RETURN actualizados;
END $$;
REVOKE ALL ON FUNCTION iglesia.conciliar_adquisiciones_escalonadas() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iglesia.conciliar_adquisiciones_escalonadas() TO abonos_app;
COMMIT;
