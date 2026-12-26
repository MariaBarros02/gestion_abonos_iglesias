"""Carga sintética de 100 sesiones independientes, sólo desde Compose QA.
Las sesiones de prueba se abren en PostgreSQL; esta prueba no sustituye
la comprobación HTTP real de CAPTCHA del conjunto funcional.
"""
import hashlib
import os
from pathlib import Path
import secrets
import statistics
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from urllib.error import HTTPError
from urllib.request import Request, urlopen

import psycopg

database = {
    "host":os.environ["DB_HOST"],
    "port":int(os.environ["DB_PORT"]),
    "dbname":os.environ["DB_NAME"],
    "user":os.environ["DB_USER"],
    "password":Path(os.environ["DB_PASSWORD_FILE"]).read_text().rstrip("\r\n"),
}
tokens=[]
with psycopg.connect(**database) as con:
    doc_type=con.execute(
        "SELECT id FROM portal.catalogos_registro WHERE tipo='documento' "
        "AND nombre='Documento ficticio portal'"
    ).fetchone()[0]
    for _ in range(100):
        token=secrets.token_urlsafe(32)
        fingerprint=hashlib.sha256(token.encode()).hexdigest()
        authenticated=con.execute(
            "SELECT acceso.abrir_consulta_integrante(%s,%s,%s,%s)",
            (fingerprint,doc_type,'00000123',18),
        ).fetchone()[0]
        assert authenticated
        tokens.append(token)


def consult(token):
    started=time.perf_counter()
    request=Request(
        "http://frontend:8080/api/v1/public/mis-aportes/resumen",
        headers={"Cookie":"abonos_consulta_integrante="+token},
    )
    try:
        with urlopen(request,timeout=20) as response:
            body=response.read()
            status=response.status
            assert response.headers.get("Cache-Control")=="no-store"
    except HTTPError as exc:
        status=exc.code
        body=exc.read()
    return (time.perf_counter()-started)*1000,status,len(body)


with ThreadPoolExecutor(max_workers=100) as pool:
    samples=[future.result() for future in as_completed(
        [pool.submit(consult,token) for token in tokens])]
times=sorted(value[0] for value in samples)
failures=[status for _,status,_ in samples if status!=200]
p50=statistics.median(times)
p95=times[int((len(times)-1)*0.95)]
print(
    f"Carga QA: sesiones=100 solicitudes=100 errores={len(failures)} "
    f"p50={p50:.0f}ms p95={p95:.0f}ms max={max(times):.0f}ms",
    flush=True,
)
assert not failures, f"Errores HTTP bajo carga: {failures[:10]}"
