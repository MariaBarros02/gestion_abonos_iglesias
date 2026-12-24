"""Consultas analíticas: las agregaciones residen en funciones PostgreSQL autorizadas."""
from datetime import date
from decimal import Decimal
from io import BytesIO

import psycopg
from fastapi import APIRouter, HTTPException, Query, Request, Response
from openpyxl import Workbook
from openpyxl.styles import Alignment, Font, PatternFill
from openpyxl.utils import get_column_letter

from app.auth import require_roles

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
}
FINANCIAL = {
    "recaudacion_periodo", "recaudacion_concepto", "metodos",
    "anulaciones", "devoluciones", "traslados", "operadores",
    "pendientes", "personas",
}

def period_check(start: date, end: date):
    if start > end or (end - start).days > 36525:
        raise HTTPException(422, detail="periodo_invalido")

def report_check(kind: str):
    if kind not in TITLES:
        raise HTTPException(422, detail="reporte_no_disponible")

def fetch_report(connection, fingerprint: str, kind: str, start: date, end: date, limit: int, offset: int):
    return connection.execute(
        "SELECT acceso.consultar_reporte_analitico(%s,%s,%s,%s,%s,%s)",
        (fingerprint, kind, start, end, limit, offset)
    ).fetchone()[0]

@router.get("/dashboard")
def dashboard(request: Request, desde: date, hasta: date):
    session = require_roles(request, "pastoral", "operador")
    period_check(desde, hasta)
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute(
            "SELECT acceso.panel_analitico(%s,%s,%s)", (session.huella, desde, hasta)
        ).fetchone()[0]
    return result

@router.get("/reportes")
def reports(
    request: Request, tipo: str, desde: date, hasta: date,
    limite: int = Query(default=20, ge=1, le=100),
    offset: int = Query(default=0, ge=0, le=1000000),
):
    session = require_roles(request, "pastoral", "operador")
    period_check(desde, hasta)
    report_check(tipo)
    with psycopg.connect(**request.app.state.database) as connection:
        return fetch_report(connection, session.huella, tipo, desde, hasta, limite, offset)

def spreadsheet_safe(value):
    """Evita inyección de fórmulas y preserva identificadores como texto."""
    if isinstance(value, Decimal):
        return value
    if isinstance(value, str):
        if value.lstrip().startswith(("=", "+", "-", "@", "\t", "\r")):
            return "'" + value
        return value
    return value

@router.get("/reportes/exportar")
def export_report(request: Request, tipo: str, desde: date, hasta: date):
    # Autorización en servidor: el operador no puede exportar ni por URL directa.
    session = require_roles(request, "pastoral")
    period_check(desde, hasta)
    report_check(tipo)
    if tipo not in FINANCIAL:
        raise HTTPException(403, detail="exportacion_no_autorizada")

    with psycopg.connect(**request.app.state.database) as connection:
        info = connection.execute(
            "SELECT nombre,moneda FROM iglesia.instancia WHERE id=1"
        ).fetchone() if False else None
        # El rol de aplicación no tiene SELECT directo sobre el esquema privado.
        rows = []
        offset = 0
        total = None
        while total is None or offset < total:
            page = fetch_report(connection, session.huella, tipo, desde, hasta, 500, offset)
            total = int(page["total"])
            batch = page["items"]
            rows.extend(batch)
            offset += len(batch)
            if not batch:
                break

    book = Workbook()
    sheet = book.active
    sheet.title = "Detalle"
    sheet.append([TITLES[tipo]])
    sheet.append([f"Periodo: {desde.isoformat()} a {hasta.isoformat()}"])
    sheet.append([f"Registros filtrados: {total}"])
    sheet.append([])
    cols = list(rows[0].keys()) if rows else ["resultado"]
    sheet.append([key.replace("_", " ").capitalize() for key in cols])
    for values in rows:
        sheet.append([spreadsheet_safe(values.get(key)) for key in cols])
    primary = "24476B"
    for row in (1, 5):
        for cell in sheet[row][:max(1,len(cols))]:
            cell.fill = PatternFill("solid", fgColor=primary)
            cell.font = Font(bold=True, color="FFFFFF")
    for row in sheet.iter_rows(min_row=6):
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
    sheet.freeze_panes = "A6"
    if rows:
        sheet.auto_filter.ref = f"A5:{get_column_letter(len(cols))}{5+len(rows)}"
    content = BytesIO()
    book.save(content)
    return Response(
        content=content.getvalue(),
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": f'attachment; filename="reporte-{tipo}-{desde.isoformat()}-{hasta.isoformat()}.xlsx"',
                 "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"},
    )
