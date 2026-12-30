BEGIN;
SELECT pg_advisory_xact_lock(87102);

-- El migrador local reaplica 056 (consulta individual) y puede omitir 057
-- cuando detecta 059. Reinstalar siempre al final la validación de sesión
-- que permite códigos individuales Y generales, sin relajar autorizaciones.
CREATE OR REPLACE FUNCTION acceso.integrante_de_consulta(
 p_hash text,p_renovar boolean DEFAULT false)
RETURNS bigint LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE member_id bigint; instante timestamptz:=clock_timestamp();
BEGIN
 SELECT s.integrante_id INTO member_id
 FROM iglesia.sesion s
 JOIN iglesia.integrante i ON i.id=s.integrante_id
 JOIN iglesia.persona p ON p.id=i.id
 LEFT JOIN iglesia.sesion_codigo_menor sm ON sm.hash_sesion=s.hash_token
 LEFT JOIN iglesia.codigo_consulta_menor cm ON cm.id=sm.codigo_id
 WHERE s.hash_token=p_hash AND s.usuario_id IS NULL AND s.revocada IS NULL
   AND s.vence>instante AND s.ultima_actividad>instante-interval '10 minutes'
   AND i.estado IN ('activo','retirado') AND NOT i.tratamiento_restringido
   AND (SELECT c.estado FROM iglesia.consentimiento c WHERE c.integrante_id=i.id
       ORDER BY c.fecha DESC,c.id DESC LIMIT 1)='aceptado'
   AND (
     (p.nacimiento<=((instante AT TIME ZONE
       (SELECT zona_horaria FROM iglesia.instancia WHERE id=1))::date
        -make_interval(years=>18))::date AND sm.hash_sesion IS NULL)
     OR
     (sm.hash_sesion IS NOT NULL
       AND ((cm.integrante_id=i.id AND cm.alcance='individual')
            OR (cm.alcance='general' AND cm.integrante_id IS NULL))
       AND cm.revocado IS NULL AND cm.fin>instante
       AND acceso.menor_elegible_consulta(i.id,18))
   );
 IF member_id IS NULL THEN
   RAISE EXCEPTION 'sesion_consulta_expirada' USING ERRCODE='42501';
 END IF;
 IF p_renovar THEN
   UPDATE iglesia.sesion SET ultima_actividad=instante,
     vence=least(instante+interval '10 minutes',
       coalesce((SELECT c.fin FROM iglesia.sesion_codigo_menor sc
                 JOIN iglesia.codigo_consulta_menor c ON c.id=sc.codigo_id
                 WHERE sc.hash_sesion=p_hash),
                instante+interval '10 minutes'))
   WHERE hash_token=p_hash AND revocada IS NULL
     AND ultima_actividad>instante-interval '10 minutes' AND vence>instante;
   IF NOT FOUND THEN
     RAISE EXCEPTION 'sesion_consulta_expirada' USING ERRCODE='42501';
   END IF;
 END IF;
 RETURN member_id;
END $$;

COMMIT;
