"""Pastoral event administration. Database functions enforce actor and seat invariants."""
import base64
import binascii
import hashlib
from decimal import Decimal
from typing import Annotated, Literal

import psycopg
from fastapi import APIRouter, HTTPException, Path, Request, Response
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from pydantic import AwareDatetime, BaseModel, Field, SecretStr, StringConstraints, model_validator

from app.auth import require_roles, require_same_origin
from app.captcha import CaptchaAction, require_captcha
from app.portal import Limite, Offset, Pagina, paginate


router = APIRouter(prefix="/api/v1/admin/eventos", tags=["Eventos"])
fund_router = APIRouter(prefix="/api/v1/admin/recaudos", tags=["Recaudos"])
public_router = APIRouter(prefix="/api/v1/public/eventos", tags=["Inscripciones a eventos"])
Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=160)]
Reason = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=1000)]
Id = Annotated[int, Field(gt=0, le=2**63 - 1)]
RouteId = Annotated[int, Path(gt=0, le=2**63 - 1)]


def image_value(value: str | None):
    if value is None:
        return None
    try:
        mime, data = value.split(";base64,", 1)
        raw = base64.b64decode(data, validate=True)
    except (ValueError, binascii.Error):
        raise ValueError("imagen_invalida") from None
    signatures = {
        "data:image/png": raw.startswith(b"\x89PNG\r\n\x1a\n"),
        "data:image/jpeg": raw.startswith(b"\xff\xd8\xff"),
        "data:image/webp": raw.startswith(b"RIFF") and raw[8:12] == b"WEBP",
    }
    if len(raw) > 1_000_000 or not signatures.get(mime, False):
        raise ValueError("imagen_invalida")
    return value


class FundInput(BaseModel):
    nombre: Name
    descripcion: str | None = Field(default=None, max_length=10000)
    imagen: str | None = Field(default=None, max_length=1_350_000)
    categoria_id: Id
    responsable_id: Id | None = None
    modalidad: Literal["fijo", "escalonado", "variable", "voluntario"]
    precio: Decimal | None = Field(default=None, gt=0)
    meta: Decimal | None = Field(default=None, gt=0)
    inicio: AwareDatetime | None = None
    fin: AwareDatetime | None = None
    estado: Literal["borrador", "activo"] = "borrador"
    publico: bool = False
    publicado: bool = False
    permanente: bool = False

    @model_validator(mode="after")
    def validate_fund(self):
        image_value(self.imagen)
        if (self.modalidad == "fijo") != (self.precio is not None):
            raise ValueError("precio_invalido")
        if self.fin and self.inicio and self.fin <= self.inicio:
            raise ValueError("fechas_invalidas")
        if self.publicado and (not self.publico or self.estado != "activo"):
            raise ValueError("publicacion_invalida")
        return self


class EventInput(BaseModel):
    nombre: Name
    descripcion: str | None = Field(default=None, max_length=10000)
    imagen: str | None = Field(default=None, max_length=1_350_000)
    inicio: AwareDatetime
    fin: AwareDatetime
    inscripcion_inicio: AwareDatetime
    inscripcion_fin: AwareDatetime
    recaudo_id: Id | None = None
    recaudo_datos: FundInput | None = None
    publico: bool = False
    publicado: bool = False
    autoinscripcion: bool = False
    capacidad: int | None = Field(default=None, gt=0)
    edad_min: int | None = Field(default=None, ge=0, le=150)
    edad_max: int | None = Field(default=None, ge=0, le=150)
    generos: list[Literal["F", "M", "NR"]] = Field(default_factory=list, max_length=3)
    seleccion_individual: bool = False
    elegibles: list[Id] = Field(default_factory=list, max_length=10000)
    inscritos_iniciales: list[Id] = Field(default_factory=list, max_length=10000)

    @model_validator(mode="after")
    def validate_event(self):
        image_value(self.imagen)
        if self.fin <= self.inicio or self.inscripcion_fin <= self.inscripcion_inicio:
            raise ValueError("fechas_invalidas")
        if self.edad_min is not None and self.edad_max is not None and self.edad_min > self.edad_max:
            raise ValueError("edades_invalidas")
        if self.publicado and not self.publico:
            raise ValueError("publicacion_invalida")
        if len(set(self.inscritos_iniciales)) != len(self.inscritos_iniciales):
            raise ValueError("inscritos_duplicados")
        if self.seleccion_individual and not set(self.inscritos_iniciales).issubset(self.elegibles):
            raise ValueError("inscrito_fuera_del_publico_objetivo")
        if self.recaudo_datos and self.recaudo_datos.estado != "activo":
            raise ValueError("recaudo_evento_debe_estar_activo")
        return self


class EventState(BaseModel):
    estado: Literal["activo", "finalizado", "cancelado", "archivado"]
    motivo: Reason


class ReservationPolicy(BaseModel):
    modalidad: Literal["inmediata", "minimo", "temporal"]
    minimo: Decimal | None = Field(default=None, gt=0)
    horas: int | None = Field(default=None, ge=1, le=8760)
    motivo: Reason


class ManualEnrollment(BaseModel):
    integrante_id: Id
    motivo: str | None = Field(default=None, max_length=1000)


class EnrollmentAction(BaseModel):
    accion: Literal["cancelar", "ampliar"]
    motivo: Reason
    horas: int | None = Field(default=None, ge=1, le=8760)


def session_for(request: Request):
    return require_roles(request, "pastoral")


def action(request: Request, query: str, params: tuple, errors: dict):
    require_same_origin(request)
    session = session_for(request)
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute(query, (session.huella, *params)).fetchone()[0]
        if result in errors:
            raise HTTPException(errors[result], detail=str(result))
        if result is None:
            raise HTTPException(403, detail="denegado")
    return {"resultado": result}


@fund_router.get("/disponibles")
def available_funds(request: Request):
    session = session_for(request)
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        return connection.execute("SELECT * FROM acceso.recaudos_para_evento(%s)", (session.huella,)).fetchall()


@fund_router.post("", status_code=201)
def create_fund(data: FundInput, request: Request):
    result = action(request, "SELECT acceso.crear_recaudo_evento(%s,%s)",
                    (Jsonb(data.model_dump(mode="json")),), {-1: 422})
    return {"id": result["resultado"]}


@fund_router.get("/{fund_id}")
def fund_detail(fund_id: RouteId, request: Request):
    session = session_for(request)
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute("SELECT acceso.detalle_recaudo_gestion(%s,%s)",
                                    (session.huella, fund_id)).fetchone()[0]
    if result is None:
        raise HTTPException(404, detail="recaudo_inexistente")
    return result


@fund_router.put("/{fund_id}")
def update_fund(fund_id: RouteId, data: FundInput, request: Request):
    return action(request, "SELECT acceso.editar_recaudo_gestion(%s,%s,%s)",
                  (fund_id, Jsonb(data.model_dump(mode="json"))),
                  {"inexistente": 404, "estado_invalido": 409, "catalogo_invalido": 422,
                   "precio_con_participantes": 409,
                   "denegado": 403})


@router.get("/gestion", response_model=Pagina[dict])
def list_activities(request: Request, limite: Limite = 10, offset: Offset = 0):
    session = session_for(request)
    with psycopg.connect(**request.app.state.database) as connection:
        rows = connection.execute("SELECT item FROM acceso.listar_actividades(%s,%s,%s)",
                                  (session.huella, limite + 1, offset)).fetchall()
    return paginate([row[0] for row in rows], limite, offset)


@router.get("", response_model=Pagina[dict])
def list_events(request: Request, limite: Limite = 10, offset: Offset = 0):
    session = session_for(request)
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        rows = connection.execute("SELECT * FROM acceso.listar_eventos(%s,%s,%s)",
                                  (session.huella, limite + 1, offset)).fetchall()
        for event in rows:
            connection.execute("SELECT acceso.actualizar_cupos_evento(%s,%s)", (session.huella, event["id"]))
        if rows:
            rows = connection.execute("SELECT * FROM acceso.listar_eventos(%s,%s,%s)",
                                      (session.huella, limite + 1, offset)).fetchall()
    return paginate(rows, limite, offset)


@router.get("/{event_id}")
def event_detail(event_id: RouteId, request: Request):
    session = session_for(request)
    with psycopg.connect(**request.app.state.database) as connection:
        connection.execute("SELECT acceso.actualizar_cupos_evento(%s,%s)", (session.huella, event_id))
        detail = connection.execute("SELECT acceso.detalle_evento(%s,%s)",
                                    (session.huella, event_id)).fetchone()[0]
    if detail is None:
        raise HTTPException(404, detail="evento_inexistente")
    return detail


def save_event(data: EventInput, request: Request, event_id: int | None = None):
    require_same_origin(request)
    session = session_for(request)
    if event_id is not None and data.inscritos_iniciales:
        raise HTTPException(422, detail="inscritos_iniciales_solo_creacion")
    errors = {-1: 404, -2: 409, -3: 409, -4: 409, -5: 409, -6: 422}
    enrollment_errors = {"denegado": 403, "inexistente": 404, "evento_no_disponible": 409,
                         "integrante_no_elegible": 422, "ya_inscrito": 409,
                         "politica_invalida": 409, "sin_cupos": 409}
    with psycopg.connect(**request.app.state.database) as connection:
        fund_id = data.recaudo_id
        if data.recaudo_datos:
            fund_payload = Jsonb(data.recaudo_datos.model_dump(mode="json"))
            if fund_id:
                if event_id is None:
                    raise HTTPException(422, detail="recaudo_no_asociado")
                current = connection.execute("SELECT acceso.detalle_recaudo_gestion(%s,%s)",
                                             (session.huella, fund_id)).fetchone()[0]
                if current is None:
                    raise HTTPException(404, detail="recaudo_inexistente")
                # The database event function checks the one-to-one association before commit.
                result = connection.execute("SELECT acceso.editar_recaudo_gestion(%s,%s,%s)",
                                            (session.huella, fund_id, fund_payload)).fetchone()[0]
                if result != "ok":
                    raise HTTPException(422 if result == "catalogo_invalido" else 409, detail=result)
            else:
                fund_id = connection.execute("SELECT acceso.crear_recaudo_evento(%s,%s)",
                                             (session.huella, fund_payload)).fetchone()[0]
                if fund_id is None or fund_id < 0:
                    raise HTTPException(422, detail="recaudo_invalido")
        payload = data.model_dump(mode="json", exclude={"recaudo_datos"})
        payload["recaudo_id"] = fund_id
        created = connection.execute("SELECT acceso.guardar_evento(%s,%s,%s)",
                                     (session.huella, event_id, Jsonb(payload))).fetchone()[0]
        if created in errors:
            raise HTTPException(errors[created], detail=str(created))
        if created is None:
            raise HTTPException(403, detail="denegado")
        for member_id in data.inscritos_iniciales:
            result = connection.execute("SELECT acceso.inscribir_evento(%s,%s,%s,%s)",
                                        (session.huella, created, member_id,
                                         "Inscripción inicial al crear el evento")).fetchone()[0]
            if result != "ok":
                raise HTTPException(enrollment_errors.get(result, 409),
                                    detail=f"{result}:{member_id}")
    return {"id": created}


@router.post("", status_code=201)
def create_event(data: EventInput, request: Request):
    return save_event(data, request)


@router.put("/{event_id}")
def update_event(event_id: RouteId, data: EventInput, request: Request):
    return save_event(data, request, event_id)


@router.post("/{event_id}/estado")
def state(event_id: RouteId, data: EventState, request: Request):
    return action(request, "SELECT acceso.estado_evento(%s,%s,%s,%s)",
                  (event_id, data.estado, data.motivo),
                  {"denegado": 403, "inexistente": 404, "transicion_invalida": 409, "recaudo_o_fecha_invalida": 409})


@router.post("/{event_id}/politica")
def policy(event_id: RouteId, data: ReservationPolicy, request: Request):
    return action(request, "SELECT acceso.politica_evento(%s,%s,%s,%s,%s,%s)",
                  (event_id, data.modalidad, data.minimo, data.horas, data.motivo),
                  {"denegado": 403, "inexistente": 404, "politica_invalida": 422, "motivo_requerido": 422})


@router.post("/{event_id}/inscripciones", status_code=201)
def enroll(event_id: RouteId, data: ManualEnrollment, request: Request):
    return action(request, "SELECT acceso.inscribir_evento(%s,%s,%s,%s)",
                  (event_id, data.integrante_id, data.motivo),
                  {"denegado": 403, "inexistente": 404, "evento_no_disponible": 409,
                   "motivo_requerido": 422, "integrante_no_elegible": 422, "ya_inscrito": 409,
                   "politica_invalida": 409, "sin_cupos": 409})


@router.post("/inscripciones/{enrollment_id}/accion")
def enrollment_action(enrollment_id: RouteId, data: EnrollmentAction, request: Request):
    return action(request, "SELECT acceso.gestionar_inscripcion(%s,%s,%s,%s,%s)",
                  (enrollment_id, data.accion, data.motivo, data.horas),
                  {"denegado": 403, "inexistente": 404, "motivo_requerido": 422, "accion_invalida": 409})


class PublicEnrollment(BaseModel):
    tipo_documento_id: Id
    documento: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=80)]
    codigo: SecretStr = Field(min_length=6, max_length=32)
    captcha: SecretStr = Field(min_length=1, max_length=2048)
    acepta: Literal[True]


@public_router.get("/{event_id}/inscripcion")
def public_event(event_id: RouteId, request: Request):
    with psycopg.connect(**request.app.state.database) as connection:
        record = connection.execute("SELECT acceso.evento_autonomo(%s)", (event_id,)).fetchone()[0]
    if record is None:
        raise HTTPException(404, detail="evento_no_disponible")
    record["sitio"] = request.app.state.settings.captcha_site_key if request.app.state.settings.captcha_enabled else None
    return record


@public_router.get("/{event_id}/imagen", response_class=Response)
def public_event_image(event_id: RouteId, request: Request):
    with psycopg.connect(**request.app.state.database) as connection:
        value = connection.execute("SELECT portal.imagen_evento(%s)", (event_id,)).fetchone()[0]
    if not value:
        raise HTTPException(404)
    try:
        mime, encoded = value.split(";base64,", 1)
        raw = base64.b64decode(encoded, validate=True)
    except (ValueError, binascii.Error):
        raise HTTPException(404) from None
    if mime not in ("data:image/png", "data:image/jpeg", "data:image/webp") or len(raw) > 1_000_000:
        raise HTTPException(404)
    return Response(raw, media_type=mime[5:], headers={"X-Content-Type-Options": "nosniff", "Cache-Control": "private, max-age=300"})


@public_router.get("/recaudos/{fund_id}/imagen", response_class=Response)
def public_fund_image(fund_id: RouteId, request: Request):
    with psycopg.connect(**request.app.state.database) as connection:
        value = connection.execute("SELECT portal.imagen_recaudo(%s)", (fund_id,)).fetchone()[0]
    if not value:
        raise HTTPException(404)
    try:
        mime, encoded = value.split(";base64,", 1)
        raw = base64.b64decode(encoded, validate=True)
    except (ValueError, binascii.Error):
        raise HTTPException(404) from None
    if mime not in ("data:image/png", "data:image/jpeg", "data:image/webp") or len(raw) > 1_000_000:
        raise HTTPException(404)
    return Response(raw, media_type=mime[5:], headers={"X-Content-Type-Options": "nosniff", "Cache-Control": "private, max-age=300"})


@public_router.post("/{event_id}/inscripcion", status_code=201)
def public_enroll(event_id: RouteId, data: PublicEnrollment, request: Request):
    require_same_origin(request)
    require_captcha(request.app.state.settings, data.captcha.get_secret_value(), CaptchaAction.AUTOINSCRIPCION)
    fingerprint = hashlib.sha256(data.codigo.get_secret_value().encode()).hexdigest()
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute("SELECT acceso.autoinscribir_evento(%s,%s,%s,%s)",
                                    (event_id, fingerprint, data.tipo_documento_id, data.documento)).fetchone()[0]
        if result != "ok":
            raise HTTPException(409 if result in ("ya_inscrito", "sin_cupos", "evento_no_disponible") else 422,
                                detail=result)
    return {"estado": "inscrito"}
