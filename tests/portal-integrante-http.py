"""Pruebas HTTP del portal deshabilitado (ejecutar contra Compose local)."""
import json
import sys
from urllib.error import HTTPError
from urllib.request import Request, urlopen

base=sys.argv[1].rstrip("/")
api="/api/v1/public/mis-aportes"

def call(path,method="GET",body=None):
    data=None if body is None else json.dumps(body).encode()
    headers={"X-Abonos-Request":"1","Content-Type":"application/json"} if data else {}
    try:
        response=urlopen(Request(base+path,method=method,data=data,headers=headers),timeout=10)
    except HTTPError as error:
        response=error
    with response:
        status=response.status
        content=response.read().decode()
        assert response.headers.get("Cache-Control")=="no-store",(path,response.headers)
    return status,json.loads(content) if content else None

code,cfg=call(api+"/configuracion")
assert code==200
assert not cfg["habilitado"],"Este test está diseñado para un entorno donde el portal permanece deshabilitado"
assert cfg["sitio"] is None
assert len(cfg["tipos_documento"])>=0
for path in ("/sesion","/resumen","/movimientos?seccion=abonos",
             "/movimientos?seccion=entregados","/movimientos?seccion=recibidos"):
    status,payload=call(api+path)
    assert status==404,(path,status,payload)
status,payload=call(api+"/identificar","POST",{
    "tipo_documento_id":1,"documento":"00000123","captcha":"no-es-real",
})
assert status==404,(status,payload)
print("Portal de integrantes deshabilitado y protegido: 7 comprobaciones HTTP correctas.")
