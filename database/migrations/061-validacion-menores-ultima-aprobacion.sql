BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- Los despliegues previos de 056 podían conservar una validación más antigua.
-- Reinstalar la última comprobación de consentimiento y autorización pastoral
-- de forma aditiva tras la compatibilidad de checksums históricos.
CREATE OR REPLACE FUNCTION acceso.menor_elegible_consulta(p_integrante bigint,p_edad integer)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT EXISTS (
   SELECT 1 FROM iglesia.persona p
   JOIN iglesia.integrante i ON i.id=p.id
   WHERE p.id=p_integrante
     AND i.estado IN ('activo','retirado') AND NOT i.tratamiento_restringido
     AND p.nacimiento >
       ( (clock_timestamp() AT TIME ZONE
           (SELECT zona_horaria FROM iglesia.instancia WHERE id=1))::date
         -make_interval(years=>p_edad))::date
     AND (SELECT c.estado FROM iglesia.consentimiento c
          WHERE c.integrante_id=i.id ORDER BY c.fecha DESC,c.id DESC LIMIT 1)='aceptado'
     AND EXISTS (
       SELECT 1 FROM iglesia.consentimiento c
       JOIN iglesia.validacion_menor v ON v.consentimiento_id=c.id
       WHERE c.integrante_id=i.id AND c.estado='aceptado'
         AND c.representante_documento IS NOT NULL
         AND c.id=(SELECT c2.id FROM iglesia.consentimiento c2
                   WHERE c2.integrante_id=i.id ORDER BY c2.fecha DESC,c2.id DESC LIMIT 1)
         AND v.id=(SELECT v2.id FROM iglesia.validacion_menor v2
                   WHERE v2.consentimiento_id=c.id ORDER BY v2.fecha DESC,v2.id DESC LIMIT 1)
         AND v.resultado='aprobado'
         AND coalesce(v.comprobada_representacion,false)
         AND coalesce(v.comprobada_autorizacion,false)
     )
 )
$$;

COMMIT;
