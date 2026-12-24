BEGIN;
SELECT pg_advisory_xact_lock(87102);

CREATE OR REPLACE FUNCTION acceso.metadatos_reporte(p_huella text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE r jsonb;
BEGIN
 IF NOT EXISTS (SELECT 1 FROM acceso.sesion_activa(p_huella) s WHERE s.rol IN ('pastoral','operador'))
 THEN RAISE EXCEPTION 'acceso_denegado' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object('nombre',i.nombre,'moneda',i.moneda,'zona',i.zona_horaria,
  'color',coalesce(i.colores->>'principal','#24476B'),
  'categorias',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'nombre',c.nombre)
    ORDER BY c.nombre) FROM iglesia.categoria c WHERE c.activo),'[]'::jsonb)) INTO r
 FROM iglesia.instancia i WHERE i.id=1;
 RETURN r;
END $$;

CREATE OR REPLACE FUNCTION acceso.auditar_exportacion_reporte(
 p_huella text,p_tipo text,p_desde date,p_hasta date,p_filas integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record;
BEGIN
 SELECT * INTO actor FROM acceso.sesion_activa(p_huella);
 IF NOT FOUND OR actor.rol<>'pastoral' THEN
  RAISE EXCEPTION 'acceso_denegado' USING ERRCODE='42501';
 END IF;
 INSERT INTO iglesia.auditoria(actor_id,rol,modulo,accion,entidad,entidad_id,
   despues,origen,resultado,correlacion)
 VALUES(actor.id,actor.rol,'reportes','exportar_reporte','reporte',p_tipo,
  jsonb_build_object('desde',p_desde,'hasta',p_hasta,'registros',p_filas),
  'web','exito',gen_random_uuid());
END $$;
REVOKE ALL ON FUNCTION acceso.metadatos_reporte(text),
 acceso.auditar_exportacion_reporte(text,text,date,date,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.metadatos_reporte(text),
 acceso.auditar_exportacion_reporte(text,text,date,date,integer) TO abonos_app;
COMMIT;
