import hashlib
import secrets
from typing import Annotated

import psycopg
from fastapi import APIRouter, HTTPException, Path, Request
from psycopg.rows import dict_row
from pydantic import AwareDatetime, BaseModel, Field, StringConstraints

from app.auth import require_roles, require_same_origin
from app.portal import Limite, Offset, Pagina, paginate


router = APIRouter(prefix="/api/v1/admin/codigos", tags=["Códigos"])
CODE_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
MIN_CODE_LENGTH = 6
MAX_CODE_LENGTH = 32
DEFAULT_CODE_LENGTH = 12


class CodeEvent(BaseModel):
    id: int
    nombre: str


class NewCode(BaseModel):
    evento_id: int | None = Field(default=None, gt=0, le=2**63 - 1)
    inicio: AwareDatetime
    fin: AwareDatetime
    limite: int | None = Field(default=None, gt=0, le=2**31 - 1)
    codigo: str | None = Field(default=None, min_length=MIN_CODE_LENGTH, max_length=MAX_CODE_LENGTH,
                               pattern=r"^[A-Z0-9]{6,32}$")


class Code(NewCode):
    id: int
    evento: str | None
    usos: int
    revocado: AwareDatetime | None
    enlace: str | None = None


class MinorFinancialCodeRequest(BaseModel):
    tipo_documento_id: int = Field(gt=0)
    documento: str = Field(min_length=1, max_length=80)
    inicio: AwareDatetime
    fin: AwareDatetime


class MinorFinancialCode(BaseModel):
    id: int
    integrante_id: int
    nombre: str
    documento: str
    inicio: AwareDatetime
    fin: AwareDatetime
    usos: int
    revocado: AwareDatetime | None


class Revocation(BaseModel):
    motivo: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=1000)]


@router.get("", response_model=Pagina[Code])
def get_codes(request: Request, limite: Limite = 20, offset: Offset = 0):
    session = require_roles(request, "pastoral")
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        rows = connection.execute(
            "SELECT * FROM acceso.listar_codigos_visibles(%s,%s,%s)", (session.huella, limite + 1, offset),
        ).fetchall()
    base_url = request.app.state.settings.base_url
    for row in rows:
        row["enlace"] = (f"{base_url}/?view=registro#codigo={row['codigo']}" if row["evento_id"] is None
                         else f"{base_url}/?view=inscripcion-evento&id={row['evento_id']}#codigo={row['codigo']}") if row["codigo"] else None
    return paginate(rows, limite, offset)


@router.get("/eventos", response_model=list[CodeEvent])
def get_events(request: Request):
    session = require_roles(request, "pastoral")
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        return connection.execute("SELECT * FROM acceso.eventos_para_codigos(%s)", (session.huella,)).fetchall()


@router.post("", status_code=201)
def add_code(data: NewCode, request: Request):
    require_same_origin(request)
    session = require_roles(request, "pastoral")
    token = data.codigo or "".join(secrets.choice(CODE_ALPHABET) for _ in range(DEFAULT_CODE_LENGTH))
    fingerprint = hashlib.sha256(token.encode()).hexdigest()
    try:
        with psycopg.connect(**request.app.state.database) as connection:
            code_id = connection.execute(
                "SELECT acceso.crear_codigo_visible(%s,%s,%s,%s,%s,%s,%s)",
                (session.huella, data.evento_id, fingerprint, token, data.inicio, data.fin, data.limite),
            ).fetchone()[0]
            if code_id is None:
                raise HTTPException(403, detail="rol_no_permitido")
            if code_id in (-1, -3):
                raise HTTPException(422, detail="codigo_o_fechas_invalidas")
            if code_id == -2:
                raise HTTPException(404, detail="evento_no_disponible")
    except psycopg.errors.UniqueViolation:
        raise HTTPException(409, detail="codigo_duplicado") from None
    base_url = request.app.state.settings.base_url
    link = (f"{base_url}/?view=registro#codigo={token}" if data.evento_id is None else
            f"{base_url}/?view=inscripcion-evento&id={data.evento_id}#codigo={token}")
    return {"id": code_id, "codigo": token, "enlace": link}


@router.patch("/{code_id}/revocacion", status_code=204)
def revoke_code(code_id: Annotated[int, Path(gt=0, le=2**63 - 1)], data: Revocation, request: Request):
    require_same_origin(request)
    session = require_roles(request, "pastoral")
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute(
            "SELECT acceso.revocar_codigo(%s,%s,%s)", (session.huella, code_id, data.motivo),
        ).fetchone()[0]
        if result != "ok":
            raise HTTPException(403 if result == "denegado" else 404, detail=result)


@router.get("/menores/tipos-documento")
def minor_financial_document_types(request: Request):
    require_roles(request, "pastoral")
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as conn:
        return conn.execute(
            "SELECT id,nombre FROM iglesia.tipo_documento WHERE activo ORDER BY nombre"
        ).fetchall()


@router.get("/menores", response_model=Pagina[MinorFinancialCode])
def minor_financial_codes(request: Request, limite: Limite = 20, offset: Offset = 0):
    session = require_roles(request, "pastoral")
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        rows = connection.execute(
            "SELECT * FROM acceso.listar_codigos_consulta_menor(%s,%s,%s)",
            (session.huella, limite + 1, offset),
        ).fetchall()
    return paginate(rows, limite, offset)


@router.post("/menores", status_code=201)
def add_minor_financial_code(data: MinorFinancialCodeRequest, request: Request):
    require_same_origin(request)
    session = require_roles(request, "pastoral")
    # Los códigos de menores son aleatorios, de 24 caracteres y un solo uso.
    # Nunca permitir códigos de 6 caracteres ni reutilizar códigos de eventos.
    token = "".join(secrets.choice(CODE_ALPHABET) for _ in range(24))
    fingerprint = hashlib.sha256(token.encode()).hexdigest()
    with psycopg.connect(**request.app.state.database) as connection:
        code_id = connection.execute(
            "SELECT acceso.crear_codigo_consulta_menor(%s,%s,%s,%s,%s,%s,%s)",
            (session.huella, data.tipo_documento_id, data.documento,
             fingerprint, data.inicio, data.fin, request.app.state.settings.minor_age),
        ).fetchone()[0]
        if code_id is None:
            raise HTTPException(403, detail="rol_no_permitido")
        if code_id == -1:
            raise HTTPException(422, detail="codigo_o_fechas_invalidas")
        if code_id == -2:
            raise HTTPException(422, detail="menor_sin_autorizacion_vigente")
    # Mostrar el secreto solo en la respuesta inicial, no en listados posteriores.
    return {"id": code_id, "codigo": token}


@router.patch("/menores/{code_id}/revocacion", status_code=204)
def revoke_minor_financial_code(
    code_id: Annotated[int, Path(gt=0, le=2**63 - 1)],
    data: Revocation, request: Request,
):
    require_same_origin(request)
    session = require_roles(request, "pastoral")
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute(
            "SELECT acceso.revocar_codigo_consulta_menor(%s,%s,%s)",
            (session.huella, code_id, data.motivo),
        ).fetchone()[0]
    if result != "ok":
        raise HTTPException(
            403 if result == "denegado" else 422 if result == "invalidos" else 404,
            detail=result,
        )
