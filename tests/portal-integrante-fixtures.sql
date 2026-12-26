-- Datos sintéticos de integración: sólo en un contenedor de pruebas aislado.
BEGIN;
INSERT INTO iglesia.instancia(id,nombre,pais,moneda,zona_horaria,locale)
VALUES(1,'Iglesia ficticia QA','CO','COP','America/Bogota','es-CO');
INSERT INTO iglesia.tipo_documento(nombre) VALUES('Documento ficticio portal');
INSERT INTO iglesia.categoria(nombre) VALUES('Prueba financiera del portal');
INSERT INTO iglesia.medio_pago(nombre) VALUES('Efectivo de pruebas');
INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
SELECT d.id,x.doc,x.nombres,x.apellidos,x.nacimiento,'NR'
FROM iglesia.tipo_documento d
CROSS JOIN (VALUES
  ('qa-administracion','Administración','Pruebas','1970-01-01'::date),
  ('00000123','Integrante','Principal','1990-01-01'::date),
  ('00000456','Integrante','Segundo','1990-01-01'::date),
  ('00000789','Integrante','Menor','2015-01-01'::date),
  ('00000999','Integrante','Retirado','1980-01-01'::date)
) x(doc,nombres,apellidos,nacimiento)
WHERE d.nombre='Documento ficticio portal';
INSERT INTO iglesia.usuario(persona_id,correo,hash_clave,rol,estado)
SELECT id,'qa-member-portal@example.test','hash-solo-pruebas','pastoral','activo'
FROM iglesia.persona WHERE documento='qa-administracion';
INSERT INTO iglesia.politica_privacidad(version,contenido,publicada,autor_id)
SELECT 'politica-qa-consulta','Política ficticia de pruebas',
  clock_timestamp()-interval '1 day',id FROM iglesia.usuario WHERE correo='qa-member-portal@example.test';
INSERT INTO iglesia.integrante(id,estado)
SELECT id,CASE WHEN documento='00000999' THEN 'retirado' ELSE 'activo' END
FROM iglesia.persona WHERE documento IN ('00000123','00000456','00000789','00000999');
INSERT INTO iglesia.consentimiento(integrante_id,politica_id,estado,medio)
SELECT p.id,pol.id,'aceptado','qa' FROM iglesia.persona p
CROSS JOIN iglesia.politica_privacidad pol
WHERE p.documento IN ('00000123','00000456','00000789','00000999')
AND pol.version='politica-qa-consulta';
INSERT INTO iglesia.recaudo(nombre,categoria_id,modalidad,precio,estado)
SELECT 'Recaudo protegido QA',c.id,'fijo',100000,'activo'
FROM iglesia.categoria c WHERE c.nombre='Prueba financiera del portal';
INSERT INTO iglesia.participante(recaudo_id,integrante_id,estado,compromiso)
SELECT r.id,p.id,'activo',100000
FROM iglesia.recaudo r JOIN iglesia.persona p ON p.documento IN ('00000123','00000456')
WHERE r.nombre='Recaudo protegido QA';
INSERT INTO iglesia.movimiento(recaudo_id,participante_id,beneficiario_id,pagador_id,
  registrador_id,medio_id,tipo,monto,moneda,recepcion_original,efectivo,correlacion,origen)
SELECT r.id,pp.id,pp.integrante_id,pag.id,u.id,mp.id,'abono',t.monto,'COP',
  clock_timestamp()-interval '1 hour',clock_timestamp()-interval '1 hour',gen_random_uuid(),'manual'
FROM (VALUES ('00000123','00000123',30000::numeric),
             ('00000456','00000123',50000::numeric),
             ('00000123','00000456',10000::numeric)) t(beneficiario,pagador,monto)
JOIN iglesia.persona pag ON pag.documento=t.pagador
JOIN iglesia.persona benef ON benef.documento=t.beneficiario
JOIN iglesia.participante pp ON pp.integrante_id=benef.id
JOIN iglesia.recaudo r ON r.id=pp.recaudo_id AND r.nombre='Recaudo protegido QA'
CROSS JOIN iglesia.usuario u CROSS JOIN iglesia.medio_pago mp
WHERE u.correo='qa-member-portal@example.test' AND mp.nombre='Efectivo de pruebas';
COMMIT;
