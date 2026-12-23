from datetime import date
from typing import Annotated, Literal

import psycopg
from fastapi import APIRouter, HTTPException, Path, Request
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from pydantic import AwareDatetime, BaseModel, Field, StringConstraints, model_validator

from app.auth import current_session, require_same_origin
from app.portal import Limite, Offset, Pagina, paginate


router = APIRouter(prefix="/api/v1/admin/menores", tags=["Autorización de menores"])
ShortText = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=160)]
Evidence = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=4_000)]
PositiveId = Annotated[int, Field(gt=0, le=2**63 - 1)]


class Solicitud(BaseModel, extra="forbid"):
    documento: ShortText
    tipo_documento_id: PositiveId
    nombres: ShortText
    apellidos: ShortText
    nacimiento: date
    genero: Literal["F", "M", "NR"]
    politica_id: PositiveId
    autorizada: AwareDatetime
    medio: Literal["presencial", "declaracion_digital"]
    representante_nombre: ShortText
    representante_tipo_id: PositiveId
    representante_documento: ShortText
    representante_relacion: Literal["padre", "madre", "tutor", "representante_legal"]
    representante_telefono: ShortText


class RegistroAutorizado(Solicitud):
    declaracion: Evidence
    comprobada_representacion: Literal[True]
    comprobada_autorizacion: Literal[True]


class Revision(BaseModel, extra="forbid"):
    resultado: Literal["aprobado", "rechazado"]
    motivo_rechazo: Evidence | None = None
    comprobada_representacion: bool
    comprobada_autorizacion: bool

    @model_validator(mode="after")
    def check_result(self):
        if self.resultado == "rechazado" and not self.motivo_rechazo:
            raise ValueError("El rechazo requiere motivo.")
        if self.resultado == "aprobado" and self.motivo_rechazo:
            raise ValueError("Una aprobación no incluye motivo de rechazo.")
        return self


class Pendiente(BaseModel):
    id: int
    integrante_id: int
    nombre: str
    edad: int
    representante: str
    representante_relacion: str
    autorizada: AwareDatetime
    ultimo_resultado: str | None


class TipoDocumento(BaseModel):
    id: int
    nombre: str


def require_staff(request: Request):
    session = current_session(request)
    if session.usuario.rol not in {"pastoral", "operador"}:
        raise HTTPException(403, detail="rol_no_permitido")
    return session


def require_minor_approval(request: Request):
    settings = request.app.state.settings
    if settings.environment == "production" and not settings.minor_authorization_approved:
        raise HTTPException(503, detail="autorizacion_menores_pendiente")
    return settings


@router.get("/tipos-documento", response_model=list[TipoDocumento])
def document_types(request: Request):
    session = require_staff(request)
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        return connection.execute("SELECT * FROM acceso.documentos_menores(%s)", (session.huella,)).fetchall()


class PoliticaAutorizacion(BaseModel):
    id: int
    version: str
    publicada: AwareDatetime


@router.get("/politicas", response_model=list[PoliticaAutorizacion])
def policies(request: Request):
    session = require_staff(request)
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        return connection.execute("SELECT * FROM acceso.politicas_autorizacion(%s)", (session.huella,)).fetchall()


@router.get("/solicitudes", response_model=Pagina[Pendiente])
def pending(request: Request, limite: Limite = 20, offset: Offset = 0):
    session = require_staff(request)
    settings = require_minor_approval(request)
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        rows = connection.execute(
            "SELECT * FROM acceso.listar_solicitudes_menor(%s, %s, %s, %s)",
            (session.huella, limite + 1, offset, settings.timezone),
        ).fetchall()
    return paginate(rows, limite, offset)


@router.get("/autorizaciones", response_model=Pagina[Pendiente])
def approved_authorizations(request: Request, limite: Limite = 20, offset: Offset = 0):
    session = require_staff(request)
    settings = require_minor_approval(request)
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        rows = connection.execute(
            "SELECT * FROM acceso.listar_autorizaciones_menor(%s,%s,%s,%s)",
            (session.huella, limite + 1, offset, settings.timezone),
        ).fetchall()
    return paginate(rows, limite, offset)


@router.post("/registro-autorizado", status_code=201)
def register_authorized(data: RegistroAutorizado, request: Request):
    """One transaction for the child, explicit consent, review evidence and activation.

    Existing pending records are deliberately not approved implicitly: their
    established verification process remains available for historical cases.
    """
    require_same_origin(request)
    session = require_staff(request)
    settings = require_minor_approval(request)
    with psycopg.connect(**request.app.state.database) as connection:
        # Prevent simultaneous submissions of the same identity in this workflow.
        connection.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s,0))",
                           (data.documento,))
        pending = connection.execute(
            """SELECT 1 FROM iglesia.persona p JOIN iglesia.integrante i ON i.id=p.id
               JOIN iglesia.consentimiento c ON c.integrante_id=i.id
               WHERE p.documento=%s AND i.estado='pendiente' AND c.estado='aceptado'
                 AND NOT i.tratamiento_restringido LIMIT 1""",
            (data.documento,),
        ).fetchone()
        if pending:
            raise HTTPException(409, detail="solicitud_menor_ya_existente")
        result = connection.execute(
            "SELECT acceso.registrar_solicitud_menor(%s,%s,%s,%s)",
            (session.huella, Jsonb(data.model_dump(mode="json")),
             settings.minor_age, settings.timezone),
        ).fetchone()[0]
        if result is None:
            raise HTTPException(403, detail="rol_no_permitido")
        if result <= 0:
            status, code = {
                -1: (422, "edad_o_fecha_invalida"),
                -2: (422, "tipo_o_politica_invalida"),
                -3: (409, "documento_no_disponible"),
            }[result]
            raise HTTPException(status, detail=code)
        validated = connection.execute(
            "SELECT acceso.validar_solicitud_menor(%s,%s,%s)",
            (session.huella, result, Jsonb({
                "resultado": "aprobado",
                "comprobada_representacion": True,
                "comprobada_autorizacion": True,
            })),
        ).fetchone()[0]
        if validated != "ok":
            # The connection context rolls back the entire registration.
            raise HTTPException(409 if validated == "no_pendiente" else 422,
                                detail=validated)
    return {"id": result, "estado": "activo", "autorizacion": "aprobada"}


@router.post("/solicitudes", status_code=201)
def register(data: Solicitud, request: Request):
    require_same_origin(request)
    session = require_staff(request)
    settings = require_minor_approval(request)
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute(
            "SELECT acceso.registrar_solicitud_menor(%s, %s, %s, %s)",
            (session.huella, Jsonb(data.model_dump(mode="json")), settings.minor_age, settings.timezone),
        ).fetchone()[0]
        if result is None:
            raise HTTPException(403, detail="rol_no_permitido")
        if result <= 0:
            status, code = {
                -1: (422, "edad_o_fecha_invalida"),
                -2: (422, "tipo_o_politica_invalida"),
                -3: (409, "documento_no_disponible"),
            }[result]
            raise HTTPException(status, detail=code)
    return {"id": result, "estado": "pendiente"}


@router.post("/solicitudes/{solicitud_id}/validacion")
def validate(solicitud_id: Annotated[int, Path(gt=0, le=2**63 - 1)], data: Revision, request: Request):
    require_same_origin(request)
    session = require_staff(request)
    require_minor_approval(request)
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute(
            "SELECT acceso.validar_solicitud_menor(%s, %s, %s)",
            (session.huella, solicitud_id, Jsonb(data.model_dump(mode="json"))),
        ).fetchone()[0]
        if result != "ok":
            raise HTTPException(
                {"denegado": 403, "inexistente": 404, "no_pendiente": 409, "evidencia_incompleta": 422}[result], detail=result,
            )
    return {"resultado": data.resultado}
