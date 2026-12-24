"""HTTP de regresión para Dashboard/Reportes contra entorno de pruebas aislado.

Uso: python tests/analytics-http.py http://localhost:8000
Requiere cuentas ficticias definidas por los fixtures de integración.
No cambia datos financieros ni realiza operaciones destructivas.
"""
import json
import sys
from io import BytesIO
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen
from zipfile import ZipFile

BASE = sys.argv[1].rstrip("/")
HEADER = {"X-Abonos-Request": "1"}
PERIOD = {"desde": "2026-01-01", "hasta": "2026-12-31"}


def call(path, expected, *, cookie=None, csrf=False, method="GET", body=None):
    headers = dict(HEADER) if csrf else {}
    if cookie:
        headers["Cookie"] = cookie
    if body is not None:
        headers["Content-Type"] = "application/json"
    payload = json.dumps(body).encode() if body is not None else None
    try:
        response = urlopen(Request(BASE + path, headers=headers, method=method, data=payload), timeout=20)
    except HTTPError as error:
        response = error
    with response:
        assert response.status == expected, (path, expected, response.status, response.read(500))
        return response.read(), response.headers


def login(role):
    data, headers = call("/api/v1/auth/login", 204, method="POST", csrf=True,
                         body={"correo": f"{role}@example.test",
                               "clave": "clave-unicamente-de-prueba"})
    return headers["Set-Cookie"].split(";", 1)[0]


params = urlencode(PERIOD)
call(f"/api/v1/admin/dashboard?{params}", 401)
call(f"/api/v1/admin/reportes?{params}&tipo=recaudacion_periodo", 401)
call(f"/api/v1/admin/reportes/exportar?{params}&tipo=recaudacion_periodo", 401)
technical, operator, pastoral = (login(role) for role in ("tecnico", "operador", "pastoral"))
call(f"/api/v1/admin/dashboard?{params}", 403, cookie=technical)
call(f"/api/v1/admin/reportes?{params}&tipo=recaudacion_periodo", 403, cookie=technical)
call(f"/api/v1/admin/reportes/exportar?{params}&tipo=recaudacion_periodo", 403,
     cookie=operator, csrf=True)

for role in (operator, pastoral):
    raw, _ = call(f"/api/v1/admin/dashboard?{params}", 200, cookie=role)
    dashboard = json.loads(raw)
    assert set(("kpis","evolucion","categorias","recaudos","eventos","recientes")).issubset(dashboard)
    assert "recaudado_neto" in dashboard["kpis"]
    for kind in ("recaudacion_periodo","recaudacion_concepto","personas","pendientes",
                 "metodos","anulaciones","devoluciones","traslados","operadores",
                 "eventos","cupos","inscripciones","participantes","finanzas_eventos",
                 "ministerios","cumpleanos","importaciones","estados_integrantes","generos"):
        result, _ = call(f"/api/v1/admin/reportes?{params}&tipo={kind}&limite=5&offset=0",
                         200, cookie=role)
        page = json.loads(result)
        assert isinstance(page["total"], int) and len(page["items"]) <= 5, kind
        assert page["total"] >= len(page["items"]), kind

call(f"/api/v1/admin/reportes?{params}&tipo=inexistente", 422, cookie=pastoral)
call("/api/v1/admin/dashboard?desde=2026-12-31&hasta=2026-01-01", 422, cookie=pastoral)
call(f"/api/v1/admin/reportes/exportar?{params}&tipo=recaudacion_periodo", 403,
     cookie=pastoral)  # Sin X-Abonos-Request
document, headers = call(
    f"/api/v1/admin/reportes/exportar?{params}&tipo=recaudacion_periodo&resumen=true",
    200, cookie=pastoral, csrf=True)
assert headers["Content-Type"].startswith(
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
with ZipFile(BytesIO(document)) as workbook:
    names = set(workbook.namelist())
    assert "xl/workbook.xml" in names
    assert "xl/worksheets/sheet1.xml" in names
print("OK: permisos de roles, periodos, reportes, Excel y autenticación.")
