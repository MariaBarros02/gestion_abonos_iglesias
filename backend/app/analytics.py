"""Consultas analíticas: las agregaciones residen en funciones PostgreSQL autorizadas."""
from datetime import date, datetime, timezone
from decimal import Decimal
from io import BytesIO

import json
import re
import psycopg
from fastapi import APIRouter, HTTPException, Query, Request, Response
from fastapi.encoders import jsonable_encoder
from fastapi.responses import JSONResponse
from psycopg.types.json import set_json_loads
from openpyxl import Workbook
from openpyxl.styles import Alignment, Font, PatternFill
from openpyxl.utils import get_column_letter

from app.auth import require_roles, require_same_origin

router = APIRouter(prefix="/api/v1/admin", tags=["Dashboard y reportes"])

TITLES = {
    "recaudacion_periodo": "Recaudación por periodo",
    "recaudacion_concepto": "Recaudación por concepto",
    "metodos": "Métodos de pago",
    "anulaciones": "Anulaciones",
    "devoluciones": "Devoluciones",
    "traslados": "Traslados",
    "operadores": "Operaciones por operador",
    "pendientes": "Saldos pendientes",
    "personas": "Compromisos por integrante",
    "eventos": "Eventos",
    "cupos": "Ocupación y cupos",
    "inscripciones": "Inscripciones",
    "ministerios": "Integrantes por ministerio",
    "cumpleanos": "Cumpleaños",
    "importaciones": "Importaciones",
    "diezmos": "Diezmos por mes",
    "participantes": "Participantes de eventos",
    "finanzas_eventos": "Finanzas de eventos de pago",
    "estados_integrantes": "Estados de integrantes",
    "generos": "Integrantes por género",
}
FINANCIAL = {
    "recaudacion_periodo", "recaudacion_concepto", "metodos",
    "anulaciones", "devoluciones", "traslados", "operadores",
    "pendientes", "personas", "diezmos", "finanzas_eventos",
}

def precise_json(connection):
    # Evitar que el decodificador JSON convierta importes numeric a floats.
    set_json_loads(lambda raw: json.loads(raw, parse_float=Decimal), connection)

def response_json(data):
    return JSONResponse(jsonable_encoder(data, custom_encoder={Decimal: str}))

def period_check(start: date, end: date):
    if start > end or (end - start).days > 36525:
        raise HTTPException(422, detail="periodo_invalido")

def report_check(kind: str):
    if kind not in TITLES:
        raise HTTPException(422, detail="reporte_no_disponible")

def fetch_report(connection, fingerprint: str, kind: str, start: date, end: date,
                 limit: int, offset: int, q: str = "", categoria_id: int | None = None):
    return connection.execute(
        "SELECT acceso.consultar_reporte_analitico(%s,%s,%s,%s,%s,%s,%s,%s)",
        (fingerprint, kind, start, end, limit, offset, q, categoria_id)
    ).fetchone()[0]

@router.get("/dashboard")
def dashboard(request: Request, desde: date, hasta: date):
    session = require_roles(request, "pastoral", "operador")
    period_check(desde, hasta)
    with psycopg.connect(**request.app.state.database) as connection:
        precise_json(connection)
        result = connection.execute(
            "SELECT acceso.panel_analitico(%s,%s,%s)", (session.huella, desde, hasta)
        ).fetchone()[0]
    return response_json(result)

@router.get("/reportes/metadatos")
def report_metadata(request: Request):
    session = require_roles(request, "pastoral", "operador")
    with psycopg.connect(**request.app.state.database) as connection:
        return connection.execute(
            "SELECT acceso.metadatos_reporte(%s)", (session.huella,)
        ).fetchone()[0]

@router.get("/reportes")
def reports(
    request: Request, tipo: str, desde: date, hasta: date,
    limite: int = Query(default=20, ge=1, le=100),
    offset: int = Query(default=0, ge=0, le=1000000),
    q: str = Query(default="", max_length=200),
    categoria_id: int | None = Query(default=None, gt=0),
):
    session = require_roles(request, "pastoral", "operador")
    period_check(desde, hasta)
    report_check(tipo)
    with psycopg.connect(**request.app.state.database) as connection:
        precise_json(connection)
        return response_json(fetch_report(connection, session.huella, tipo, desde, hasta, limite, offset, q, categoria_id))

def spreadsheet_safe(value):
    """Evita inyección de fórmulas y preserva identificadores como texto."""
    if isinstance(value, Decimal):
        # Excel solo conserva 15 dígitos significativos; evitar redondear importes enormes.
        if len(value.as_tuple().digits) > 15:
            return str(value)
        return value
    if isinstance(value, str):
        if value.lstrip().startswith(("=", "+", "-", "@", "\t", "\r")):
            return "'" + value
        return value
    return value

@router.get("/reportes/exportar")
def export_report(request: Request, tipo: str, desde: date, hasta: date,
                  columnas: str = Query(default="", max_length=1000),
                  resumen: bool = True, q: str = Query(default="", max_length=200),
                  categoria_id: int | None = Query(default=None, gt=0)):
    # Autorización en servidor: el operador no puede exportar ni por URL directa.
    session = require_roles(request, "pastoral")
    require_same_origin(request)
    period_check(desde, hasta)
    report_check(tipo)
    if tipo not in FINANCIAL:
        raise HTTPException(403, detail="exportacion_no_autorizada")

    with psycopg.connect(**request.app.state.database) as connection:
        precise_json(connection)
        info = connection.execute(
            "SELECT acceso.metadatos_reporte(%s)", (session.huella,)
        ).fetchone()[0]
        # El rol de aplicación no tiene SELECT directo sobre el esquema privado.
        rows = []
        offset = 0
        total = None
        while total is None or offset < total:
            page = fetch_report(connection, session.huella, tipo, desde, hasta, 500, offset, q, categoria_id)
            total = int(page["total"])
            batch = page["items"]
            rows.extend(batch)
            offset += len(batch)
            if not batch:
                break

    book = Workbook()
    sheet = book.active
    sheet.title = "Detalle"
    cols = list(rows[0].keys()) if rows else ["resultado"]
    if columnas:
        wanted = list(dict.fromkeys(part.strip() for part in columnas.split(",") if part.strip()))
        if not wanted or len(wanted)>40 or any(part not in cols for part in wanted):
            raise HTTPException(422, detail="columnas_invalidas")
        cols = wanted
    if resumen:
        sheet.append([info.get("nombre") or "Institución"])
        sheet.append([TITLES[tipo]])
        sheet.append([f"Periodo: {desde.isoformat()} a {hasta.isoformat()} · Moneda: {info.get('moneda','COP')}"])
        sheet.append([f"Generado: {datetime.now(timezone.utc).isoformat(timespec='seconds')} · Registros: {total}"])
    header_row = 5 if resumen else 1
    if resumen: sheet.append([])
    sheet.append([key.replace("_", " ").capitalize() for key in cols])
    for values in rows:
        sheet.append([spreadsheet_safe(values.get(key)) for key in cols])
    chosen = str(info.get("color") or "#24476B").strip().lstrip("#")
    primary = chosen.upper() if re.fullmatch(r"[0-9A-Fa-f]{6}", chosen) else "24476B"
    for row in ((1, header_row) if resumen else (header_row,)):
        for cell in sheet[row][:max(1,len(cols))]:
            cell.fill = PatternFill("solid", fgColor=primary)
            cell.font = Font(bold=True, color="FFFFFF")
    for row in sheet.iter_rows(min_row=header_row + 1):
        for cell in row:
            if isinstance(cell.value, (int, float, Decimal)) and any(
                word in cols[cell.column - 1] for word in
                ("monto", "neto", "abonado", "pendiente", "compromiso",
                 "excedente", "recibido", "devuelto", "importe")
            ):
                cell.number_format = '#,##0.00'
            if isinstance(cell.value, str):
                cell.alignment = Alignment(vertical="top", wrap_text=True)
    for col, key in enumerate(cols, 1):
        max_width = max([len(str(key))] + [
            len(str(rows[n].get(key) or "")) for n in range(min(len(rows),100))
        ])
        sheet.column_dimensions[get_column_letter(col)].width = min(48, max(15, max_width + 2))
    sheet.freeze_panes = f"A{header_row+1}"
    if rows:
        sheet.auto_filter.ref = f"A{header_row}:{get_column_letter(len(cols))}{header_row+len(rows)}"
    content = BytesIO()
    book.save(content)
    # Auditoría de la operación, nunca del contenido del Excel.
    with psycopg.connect(**request.app.state.database) as connection:
        connection.execute(
            "SELECT acceso.auditar_exportacion_reporte(%s,%s,%s,%s,%s)",
            (session.huella, tipo, desde, hasta, total)
        )
    return Response(
        content=content.getvalue(),
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": f'attachment; filename="reporte-{tipo}-{desde.isoformat()}-{hasta.isoformat()}.xlsx"',
                 "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"},
    )
