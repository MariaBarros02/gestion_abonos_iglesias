"""RF-050/RF-051: Excel previews, downloadable templates and atomic batch confirmation.

All data writes and permissions are delegated to SECURITY DEFINER database
functions. The spreadsheet is never trusted as a database operation.
"""
import base64
import binascii
import hashlib
import re
from datetime import date, datetime, time
from decimal import Decimal, InvalidOperation
from io import BytesIO
from pathlib import PurePath
from zipfile import BadZipFile, ZipFile
from zoneinfo import ZoneInfo

import psycopg
from fastapi import APIRouter, HTTPException, Request, Response
from openpyxl import Workbook, load_workbook
from openpyxl.styles import Alignment, Font, PatternFill
from openpyxl.utils import get_column_letter
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field

from app.auth import require_roles, require_same_origin

router = APIRouter(prefix="/api/v1/admin/importaciones", tags=["Importaciones"])
HEADERS = {
    "integrantes": (
        "tipo_documento", "documento", "nombres", "apellidos", "nacimiento", "genero",
        "telefono", "correo", "ingreso", "ministerios", "medio", "aceptacion",
    ),
    "abonos": (
        "tipo_documento", "documento", "recaudo_id", "fecha_recepcion", "hora_recepcion",
        "monto", "medio_pago", "referencia", "notas", "sin_cupo", "justificacion",
    ),
}
REQUIRED = {
    "integrantes": {"tipo_documento", "documento", "nombres", "apellidos", "nacimiento",
                   "genero", "medio", "aceptacion"},
    "abonos": {"tipo_documento", "documento", "recaudo_id", "fecha_recepcion",
              "monto", "medio_pago"},
}
MAX_FILE_BYTES = 1_500_000
MAX_ROWS = 500


class Upload(BaseModel):
    nombre: str = Field(min_length=5, max_length=180)
    archivo: str = Field(min_length=100, max_length=2_000_000)


class Confirmation(BaseModel):
    advertencias_aceptadas: dict[str, str] = Field(default_factory=dict, max_length=500)


def authorized(request: Request):
    return require_roles(request, "pastoral", "operador")


def check_type(tipo: str):
    if tipo not in HEADERS:
        raise HTTPException(404, detail="tipo_importacion_no_disponible")


def catalogs(connection, huella):
    result = connection.execute(
        "SELECT acceso.catalogos_importacion(%s)", (huella,)
    ).fetchone()[0]
    if result is None:
        raise HTTPException(403, detail="rol_no_permitido")
    return result


@router.get("/catalogos")
def import_catalogs(request: Request):
    session = authorized(request)
    with psycopg.connect(**request.app.state.database) as connection:
        return catalogs(connection, session.huella)


def workbook_template(tipo: str, catalog: dict) -> bytes:
    book = Workbook()
    sheet = book.active
    sheet.title = "Datos"
    headers = HEADERS[tipo]
    sheet.append(list(headers))
    sheet.append([""] * len(headers))
    sheet.freeze_panes = "A2"
    sheet.auto_filter.ref = f"A1:{get_column_letter(len(headers))}2"
    for index, name in enumerate(headers, 1):
        letter = get_column_letter(index)
        cell = sheet.cell(1, index)
        cell.fill = PatternFill("solid", fgColor="155B50")
        cell.font = Font(name="Calibri", size=11, bold=True, color="FFFFFF")
        cell.alignment = Alignment(vertical="center", wrap_text=True)
        sheet.column_dimensions[letter].width = min(37, max(18, len(name) + 4))
        if name in REQUIRED[tipo]:
            sheet.cell(2, index).fill = PatternFill("solid", fgColor="E5F5EC")
        sheet.cell(2, index).number_format = "@" if name in {
            "documento", "telefono", "referencia", "hora_recepcion",
        } else "General"
    sheet.row_dimensions[1].height = 31

    guide = book.create_sheet("Instrucciones")
    rows = [
        ("IMPORTACIÓN DE " + tipo.upper(), "Complete solo la hoja Datos. No modifique los encabezados ni su orden."),
        ("Formato", "Archivo .xlsx, hasta 500 filas por lote; una fila por registro."),
        ("Campos obligatorios", ", ".join(x for x in headers if x in REQUIRED[tipo])),
        ("Campos opcionales", ", ".join(x for x in headers if x not in REQUIRED[tipo])),
        ("Validación", "Cargue el archivo, revise los errores/advertencias y confirme el lote completo."),
        ("Importante", "No mezcle filas de integrantes y abonos. La operación es solo inserción."),
        ("Duplicados", "No puede subir dos veces el mismo archivo."),
    ]
    example_document = (catalog.get("documentos") or [{"nombre": "Tipo de documento del catálogo"}])[0]["nombre"]
    example_method = (catalog.get("medios") or [{"nombre": "Medio del catálogo"}])[0]["nombre"]
    example_fund = (catalog.get("recaudos") or [{"id": "ID de recaudo del catálogo"}])[0]["id"]
    if tipo == "integrantes":
        rows.extend([
            ("nacimiento e ingreso", "Fecha AAAA-MM-DD; ingreso puede quedar vacío."),
            ("género", "F, M o NR."),
            ("ministerios", "Nombres del catálogo, separados por coma; opcional."),
            ("medio", "presencial o digital."),
            ("aceptacion", "SI: confirma el consentimiento efectivamente obtenido bajo la política vigente."),
            ("menores", "La autorización de menores se realiza en su módulo, no mediante esta plantilla."),
        ])
        example = (example_document, "DOC-EJEMPLO-001", "Nombre", "Apellido",
                   "1990-01-01", "NR", "", "ficticio@example.test", "", "", "presencial", "SI")
    else:
        rows.extend([
            ("recaudo_id", "Use el ID numérico indicado en la hoja Catálogos; el integrante debe tener inscripción/participación."),
            ("fecha_recepcion", "Fecha real AAAA-MM-DD; no puede ser futura."),
            ("hora_recepcion", "HH:MM (24 horas) o vacío si se desconoce. No invente horas históricas."),
            ("monto", "Valor positivo, hasta dos decimales."),
            ("medio_pago", "Nombre exacto de la hoja Catálogos."),
            ("sin_cupo", "SI o NO. SI requiere justificacion y no crea otro cupo."),
            ("coincidencias", "Persona, fecha e importe repetidos generan una advertencia que exige revisión."),
            ("orden", "El orden de las filas determina la prioridad al asignar el último cupo disponible."),
        ])
        example = (example_document, "DOC-EJEMPLO-001", example_fund, "2020-01-05", "", 50000,
                   example_method, "REF-EJEMPLO", "", "NO", "")
    for row in rows:
        guide.append(row)
    guide.column_dimensions["A"].width = 26
    guide.column_dimensions["B"].width = 93
    for cell in guide[1]:
        cell.fill = PatternFill("solid", fgColor="155B50")
        cell.font = Font(bold=True, color="FFFFFF")
    for row in guide.iter_rows():
        for cell in row:
            cell.alignment = Alignment(vertical="top", wrap_text=True)
        guide.row_dimensions[row[0].row].height = 34 if len(str(row[1].value)) > 70 else 25

    examples = book.create_sheet("Ejemplo")
    examples.append(list(headers))
    examples.append(list(example))
    for cell in examples[1]:
        cell.font = Font(bold=True, color="FFFFFF")
        cell.fill = PatternFill("solid", fgColor="155B50")
    for col in range(1, len(headers) + 1):
        examples.column_dimensions[get_column_letter(col)].width = max(18, len(headers[col - 1]) + 4)

    refs = book.create_sheet("Catálogos")
    refs.append(["TIPO", "ID", "NOMBRE"])
    for key, label in (("documentos", "Tipo de documento"), ("ministerios", "Ministerio"),
                       ("medios", "Medio de pago"), ("recaudos", "Recaudo")):
        for item in catalog.get(key, []):
            refs.append([label, item["id"], item["nombre"]])
    if catalog.get("politica"):
        refs.append(["Política vigente", catalog["politica"]["id"], catalog["politica"]["version"]])
    for cell in refs[1]:
        cell.font = Font(color="FFFFFF", bold=True)
        cell.fill = PatternFill("solid", fgColor="155B50")
    refs.column_dimensions["A"].width = 25
    refs.column_dimensions["B"].width = 14
    refs.column_dimensions["C"].width = 54
    book.active = 0
    output = BytesIO()
    book.save(output)
    return output.getvalue()


@router.get("/plantilla/{tipo}")
def template(tipo: str, request: Request):
    check_type(tipo)
    session = authorized(request)
    with psycopg.connect(**request.app.state.database) as connection:
        context = catalogs(connection, session.huella)
    return Response(
        workbook_template(tipo, context),
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": f'attachment; filename="plantilla_{tipo}.xlsx"',
                 "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"},
    )


def as_date(value) -> str:
    if isinstance(value, (date, datetime)):
        return value.date().isoformat() if isinstance(value, datetime) else value.isoformat()
    text = str(value or "").strip()
    if not text:
        return ""
    try:
        return date.fromisoformat(text).isoformat()
    except ValueError:
        raise HTTPException(422, detail="Use fechas con formato AAAA-MM-DD")


def as_clock(value) -> str:
    if isinstance(value, datetime):
        return value.strftime("%H:%M")
    if isinstance(value, time):
        return value.strftime("%H:%M")
    text = str(value or "").strip()
    if not text:
        return ""
    try:
        return time.fromisoformat(text).strftime("%H:%M")
    except ValueError:
        raise HTTPException(422, detail="La hora debe tener formato HH:MM")


def parse_excel(content: bytes, tipo: str, context: dict) -> list[dict]:
    try:
        with ZipFile(BytesIO(content)) as zipped:
            members = zipped.infolist()
            if len(members) > 300 or sum(item.file_size for item in members) > 9_000_000:
                raise HTTPException(413, detail="El Excel supera los límites admitidos")
        book = load_workbook(BytesIO(content), read_only=True, data_only=False, keep_links=False)
    except (BadZipFile, ValueError, KeyError, OSError) as exc:
        raise HTTPException(422, detail="Archivo Excel inválido") from exc
    try:
        if "Datos" not in book.sheetnames:
            raise HTTPException(422, detail="El Excel debe contener una hoja llamada Datos")
        sheet = book["Datos"]
        values = sheet.iter_rows(min_row=1, max_row=MAX_ROWS + 2, values_only=True)
        heading = tuple(str(value or "").strip() for value in next(values, []))
        if heading != HEADERS[tipo]:
            raise HTTPException(422, detail="Los encabezados no coinciden con la plantilla descargable")
        parsed = []
        for index, row in enumerate(values, 2):
            if all(value is None or str(value).strip() == "" for value in row):
                continue
            if index > MAX_ROWS + 1:
                raise HTTPException(413, detail="Máximo 500 filas por archivo")
            if any(isinstance(value, str) and value.startswith("=") for value in row):
                raise HTTPException(422, detail=f"No se admiten fórmulas en fila {index}")
            heading_names = HEADERS[tipo]
            data = {name: value for name, value in zip(heading_names, row)}
            for name in heading_names:
                value = data.get(name)
                if isinstance(value, str):
                    data[name] = value.strip()
                elif value is None:
                    data[name] = ""
                elif isinstance(value, (date, datetime, time)):
                    data[name] = str(value)
                else:
                    data[name] = str(value).strip()
            if isinstance(row[heading_names.index("documento")], (int, float)):
                # Excel convierte a veces 00123 en 123: no inventar ceros.
                data["documento_numerico"] = True
            if tipo == "integrantes":
                for date_key in ("nacimiento", "ingreso"):
                    raw_date = row[heading_names.index(date_key)]
                    try:
                        data[date_key] = as_date(raw_date)
                    except HTTPException:
                        # La base de datos registra el error junto a la fila.
                        data[date_key] = str(raw_date or "").strip()
                data["genero"] = data["genero"].upper()
                data["aceptacion"] = data["aceptacion"].upper()
                data["medio"] = data["medio"].lower()
            else:
                try:
                    data["fecha_recepcion"] = as_date(row[3])
                except HTTPException:
                    data["fecha_recepcion"] = str(row[3] or "").strip()
                try:
                    clock = as_clock(row[4])
                except HTTPException:
                    clock = ""
                    data["hora_recepcion_invalida"] = True
                value_sin_cupo = str(data["sin_cupo"] or "NO").upper()
                if value_sin_cupo not in ("SI", "NO"):
                    data["sin_cupo_invalido"] = True
                data["sin_cupo"] = value_sin_cupo == "SI"
                try:
                    value = Decimal(str(data["monto"]))
                    if not value.is_finite():
                        raise InvalidOperation()
                    data["monto"] = str(value)
                except (InvalidOperation, ValueError):
                    data["monto"] = str(row[5] or "").strip()
                method = next((item for item in context["medios"] if
                               item["nombre"].casefold() == data["medio_pago"].casefold()), None)
                data["medio_id"] = method["id"] if method else None
                if clock and data["fecha_recepcion"]:
                    local_time = datetime.combine(date.fromisoformat(data["fecha_recepcion"]),
                                                  time.fromisoformat(clock))
                    data["recepcion_original"] = local_time.replace(
                        tzinfo=ZoneInfo(context["zona"])).isoformat()
                    data["precision_recepcion"] = "EXACT"
                else:
                    data["precision_recepcion"] = "DATE_ONLY"
                data["recaudo_id"] = data["recaudo_id"] if str(data["recaudo_id"]).isdigit() else None
            parsed.append({"numero": index, "datos": data})
        if not parsed:
            raise HTTPException(422, detail="La hoja Datos no contiene filas para importar")
        return parsed
    finally:
        book.close()


@router.post("/{tipo}/vista-previa")
def preview(tipo: str, upload: Upload, request: Request):
    check_type(tipo)
    require_same_origin(request)
    session = authorized(request)
    name = PurePath(upload.nombre.replace("\\", "/")).name
    if not name.lower().endswith(".xlsx"):
        raise HTTPException(422, detail="La importación requiere un archivo .xlsx")
    try:
        data = base64.b64decode(upload.archivo, validate=True)
    except binascii.Error as exc:
        raise HTTPException(422, detail="El archivo no se pudo interpretar") from exc
    if len(data) > MAX_FILE_BYTES:
        raise HTTPException(413, detail="El archivo supera el límite de tamaño")
    with psycopg.connect(**request.app.state.database) as connection:
        # Hasta 500 filas: el timeout global de 1 s cancela lotes válidos.
        # SET LOCAL sólo afecta esta transacción y se restaura automáticamente.
        connection.execute("SET LOCAL statement_timeout = '15000ms'")
        context = catalogs(connection, session.huella)
        rows = parse_excel(data, tipo, context)
        try:
            result = connection.execute(
                "SELECT acceso.previsualizar_lote_importacion(%s,%s,%s,%s,%s,%s)",
                (session.huella, tipo, name, hashlib.sha256(data).hexdigest(),
                 Jsonb(rows), request.app.state.settings.minor_age),
            ).fetchone()[0]
        except psycopg.errors.UniqueViolation as exc:
            # El archivo puede tener una vista previa sin confirmar. Recuperarla
            # evita un segundo lote y permite reintentar desde la misma pantalla.
            connection.rollback()
            previous = connection.execute(
                "SELECT acceso.recuperar_vista_previa_importacion(%s,%s,%s)",
                (session.huella, tipo, hashlib.sha256(data).hexdigest()),
            ).fetchone()[0]
            if previous is not None:
                return previous
            raise HTTPException(409, detail="Este archivo ya fue importado o está reservado por otro usuario") from exc
        except psycopg.errors.RaiseException as exc:
            raise HTTPException(422, detail=str(exc).split("\n", 1)[0]) from exc
    return result


@router.get("/lotes/{lote_id}")
def batch_detail(lote_id: int, request: Request):
    session = authorized(request)
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute(
            "SELECT acceso.detalle_lote_importacion(%s,%s)", (session.huella, lote_id)
        ).fetchone()[0]
    if not result:
        raise HTTPException(404, detail="Lote no encontrado")
    return result


@router.post("/lotes/{lote_id}/confirmar")
def confirm(lote_id: int, body: Confirmation, request: Request):
    require_same_origin(request)
    session = authorized(request)
    with psycopg.connect(**request.app.state.database) as connection:
        try:
            connection.execute("SET LOCAL statement_timeout = '15000ms'")
            result = connection.execute(
                "SELECT acceso.confirmar_lote_importacion(%s,%s,%s,%s,%s)",
                (session.huella, lote_id, Jsonb(body.advertencias_aceptadas),
                 request.app.state.settings.minor_age, request.app.state.settings.timezone),
            ).fetchone()[0]
        except psycopg.errors.RaiseException as exc:
            raise HTTPException(409, detail=str(exc).split("\n", 1)[0]) from exc
    return result
