"""Integración HTTP en Compose aislado con credenciales de prueba Turnstile.
No habilitar este script contra un servicio de producción.
"""
import http.cookiejar
import json
import sys
from urllib.error import HTTPError
from urllib.request import HTTPCookieProcessor, Request, build_opener

BASE=sys.argv[1].rstrip('/')
API=BASE+'/api/v1/public/mis-aportes'
TEST_CAPTCHA='XXXX.DUMMY.TOKEN.XXXX'


def client():
    jar=http.cookiejar.CookieJar()
    return build_opener(HTTPCookieProcessor(jar)),jar


def request(opener,path,method='GET',body=None):
    payload=json.dumps(body).encode() if body is not None else None
    headers={'X-Abonos-Request':'1','Content-Type':'application/json'} if method=='POST' else {}
    req=Request(API+path,data=payload,headers=headers,method=method)
    try:
        reply=opener.open(req,timeout=15)
    except HTTPError as error:
        reply=error
    with reply:
        content=reply.read()
        response=json.loads(content) if content else None
        assert reply.headers.get('Cache-Control')=='no-store',path
        assert 'noindex' in reply.headers.get('X-Robots-Tag',''),path
        return reply.status,response


def login(opener,code,id_type):
    return request(opener,'/identificar','POST',{'tipo_documento_id':id_type,
      'documento':code,'captcha':TEST_CAPTCHA})


primary,jar=client()
second,_=client()
retired,_=client()
minor,_=client()
guest,_=client()
status,config=request(primary,'/configuracion')
assert status==200 and config['habilitado'] is True,config
doc_type=next(x['id'] for x in config['tipos_documento'] if x['nombre']=='Documento ficticio portal')
assert request(guest,'/sesion')[0]==401
assert request(guest,'/resumen')[0]==401
assert request(guest,'/movimientos?seccion=abonos')[0]==401
assert request(guest,'/compromisos/1/movimientos')[0]==401
assert login(minor,'00000789',doc_type)[0]==401,'Menor sin código no debe acceder'
assert request(minor,'/identificar','POST',{
    'tipo_documento_id':doc_type,'documento':'00000789',
    'captcha':TEST_CAPTCHA,'codigo_menor':'A1B2C3D4E5F6G7H8I9J0K1L2',
})[0]==401,'Código sin autorización emitida no debe permitir consulta'
assert login(primary,'00000123',doc_type)[0]==200,'Adulto con ceros iniciales'
assert login(second,'00000456',doc_type)[0]==200,'Segundo integrante'
assert login(retired,'00000999',doc_type)[0]==200,'Retirado con consentimiento'
assert request(primary,'/sesion')[0]==200
status,summary=request(primary,'/resumen')
assert status==200,summary
assert summary['nombre']=='Integrante Principal'
assert str(summary['indicadores']['abonado'])=='40000.00',summary
assert str(summary['indicadores']['pendiente'])=='60000.00',summary
assert str(summary['entregado'])=='80000.00',summary
assert len(summary['compromisos'])==1
assert '00000456' not in json.dumps(summary)
status,other_summary=request(second,'/resumen')
assert status==200
own_id=summary['compromisos'][0]['participante_id']
other_id=other_summary['compromisos'][0]['participante_id']
assert own_id!=other_id
assert request(primary,f'/compromisos/{other_id}/movimientos')[0] in (401,403)
assert request(second,f'/compromisos/{own_id}/movimientos')[0] in (401,403)
assert request(primary,f'/compromisos/{own_id}/movimientos')[1]['total']==2
for kind,count in (('abonos',2),('entregados',2),('recibidos',1)):
    status,result=request(primary,f'/movimientos?seccion={kind}&limite=10')
    assert status==200 and result['total']==count,(kind,result)
    assert len(result['items'])==count
    text=json.dumps(result,ensure_ascii=False)
    assert '00000456' not in text and 'Integrante Segundo' not in text
    assert 'pagador_id' not in text and 'beneficiario_id' not in text
assert request(primary,'/movimientos?seccion=abonos&limite=11')[0]==422
assert request(primary,'/movimientos?seccion=abonos&offset=-1')[0]==422
assert request(primary,'/movimientos?seccion=abonos&recaudo=999999')[1]['total']==0
assert request(primary,'/movimientos?seccion=abonos&tipo=devolucion')[1]['total']==0
# Historial unificado: tres movimientos reales, incluso siendo pagador y beneficiario.
status,history=request(primary,'/historial?limite=10')
assert status==200 and history['total']==3,history
assert len(history['items'])==3
assert len({item['id'] for item in history['items']})==3,history
assert {item['naturaleza'] for item in history['items']}=={
  'propio','recibido','para_otros'},history
for nature in ('propio','recibido','para_otros'):
    status,filtered=request(primary,'/historial?naturaleza='+nature)
    assert status==200 and filtered['total']==1,(nature,filtered)
assert request(primary,'/historial?q=ReCaUdO')[1]['total']==3
assert request(primary,'/historial?limite=11')[0]==422
assert request(guest,'/historial')[0]==401
assert request(second,'/historial')[1]['total']==2
assert 'pagador_id' not in json.dumps(history)
assert 'beneficiario_id' not in json.dumps(history)
assert request(primary,'/salir','POST')[0]==204
assert request(primary,'/sesion')[0]==401,'Sesión cerrada reutilizable'
assert request(primary,'/resumen')[0]==401
print('Integración RF-048/RF-049: pruebas HTTP reales de identidad, aislamiento, saldos, filtros y cierre satisfactorias.')
