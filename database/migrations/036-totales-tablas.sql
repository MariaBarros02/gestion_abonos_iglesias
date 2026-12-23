BEGIN;
SELECT pg_advisory_xact_lock(87102);
-- Conteos exactos con los mismos predicados y permisos que las consultas
-- ya implementadas: no se duplican filtros ni se conceden SELECT a tablas.
CREATE OR REPLACE FUNCTION acceso.total_integrantes(p_sesion text,p_filtros jsonb,p_zona text)
RETURNS bigint LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT count(*) FROM acceso.listar_integrantes(p_sesion,p_filtros,NULL,0,p_zona,false);
$$;
CREATE OR REPLACE FUNCTION acceso.total_auditoria(p_sesion text,p_desde date,p_hasta date,
 p_usuario text,p_accion text,p_origen text,p_zona text)
RETURNS bigint LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT count(*) FROM acceso.filtrar_auditoria(
 p_sesion,p_desde,p_hasta,p_usuario,p_accion,p_origen,p_zona,NULL,0);
$$;
CREATE OR REPLACE FUNCTION acceso.total_usuarios(p_sesion text,p_busqueda text)
RETURNS bigint LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT count(*) FROM acceso.buscar_cuentas(p_sesion,p_busqueda,NULL,0);
$$;
REVOKE ALL ON FUNCTION acceso.total_integrantes(text,jsonb,text),
 acceso.total_auditoria(text,date,date,text,text,text,text),
 acceso.total_usuarios(text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION acceso.total_integrantes(text,jsonb,text),
 acceso.total_auditoria(text,date,date,text,text,text,text),
 acceso.total_usuarios(text,text) TO abonos_app;
COMMIT;
