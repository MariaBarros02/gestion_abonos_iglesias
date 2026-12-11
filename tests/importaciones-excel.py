"""Verifica los XLSX reales: estructura, instrucciones y compatibilidad con el parser."""
from datetime import date, time
from io import BytesIO

from fastapi import HTTPException
from openpyxl import load_workbook

from app.imports import HEADERS, parse_excel, workbook_template

context = {
    "documentos": [{"id": 1, "nombre": "Documento de prueba"}],
    "ministerios": [{"id": 2, "nombre": "Música"}],
    "medios": [{"id": 3, "nombre": "Medio de prueba"}],
    "recaudos": [{"id": 5, "nombre": "Retiro de prueba"}],
    "politica": {"id": 9, "version": "prueba"},
    "zona": "America/Bogota",
    "moneda": "COP",
}
for tipo in HEADERS:
    raw = workbook_template(tipo, context)
    assert raw[:2] == b"PK"
    book = load_workbook(BytesIO(raw))
    assert {"Datos", "Instrucciones", "Ejemplo", "Catálogos"} <= set(book.sheetnames)
    sheet = book["Datos"]
    assert tuple(cell.value for cell in sheet[1]) == HEADERS[tipo]
    assert all(cell.value in ("", None) for cell in sheet[2])
    assert book["Ejemplo"]["A2"].value == "Documento de prueba"
    if tipo == "abonos":
        assert book["Ejemplo"]["C2"].value == 5
        assert book["Ejemplo"]["G2"].value == "Medio de prueba"
    assert any(row[0] == "Tipo de documento" for row in book["Catálogos"].values)
    if tipo == "integrantes":
        sample = {
            "tipo_documento": "Documento de prueba", "documento": "DOC-FICTICIO",
            "nombres": "Nombre", "apellidos": "Prueba", "nacimiento": date(1992, 1, 10),
            "genero": "NR", "telefono": "", "correo": "ficticio@example.test",
            "ingreso": date(2020, 1, 1), "ministerios": "Música",
            "medio": "presencial", "aceptacion": "SI",
        }
    else:
        sample = {
            "tipo_documento": "Documento de prueba", "documento": "DOC-FICTICIO",
            "recaudo_id": 5, "fecha_recepcion": date(2020, 1, 5),
            "hora_recepcion": time(14, 35), "monto": 50000,
            "medio_pago": "Medio de prueba", "referencia": "REF-TEST",
            "notas": "", "sin_cupo": "NO", "justificacion": "",
        }
    for index, key in enumerate(HEADERS[tipo], 1):
        sheet.cell(2, index).value = sample[key]
    target = BytesIO()
    book.save(target)
    rows = parse_excel(target.getvalue(), tipo, context)
    assert len(rows) == 1 and rows[0]["numero"] == 2
    result = rows[0]["datos"]
    assert result["documento"] == "DOC-FICTICIO"
    if tipo == "integrantes":
        assert result["nacimiento"] == "1992-01-10"
        assert result["ingreso"] == "2020-01-01"
        assert result["ministerios"] == "Música"
    else:
        assert result["precision_recepcion"] == "EXACT"
        assert result["recepcion_original"].startswith("2020-01-05T14:35:00-05:00")
        assert result["medio_id"] == 3
        sheet["E2"] = None
        target = BytesIO()
        book.save(target)
        result = parse_excel(target.getvalue(), tipo, context)[0]["datos"]
        assert result["precision_recepcion"] == "DATE_ONLY"
        assert result.get("recepcion_original") is None
    sheet["A2"] = "=2+2"
    target = BytesIO()
    book.save(target)
    try:
        parse_excel(target.getvalue(), tipo, context)
        raise AssertionError("Las fórmulas no pueden importarse")
    except HTTPException as error:
        assert error.status_code == 422
print("Plantillas Excel RF-050/RF-051 verificadas: estructura, fechas, métodos y fórmulas.")
