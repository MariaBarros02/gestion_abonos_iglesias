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
    objetivo: "FundTarget" = Field(default_factory=lambda: FundTarget())
    participantes: list["FundParticipant"] = Field(default_factory=list, max_length=10000)
    etapas: list["StageInput"] = Field(default_factory=list, max_length=100)
    precios_actualizados: list["IndividualPriceChange"] = Field(default_factory=list, max_length=10000)

    @model_validator(mode="after")
    def validate_fund(self):
        image_value(self.imagen)
        if (self.modalidad == "fijo") != (self.precio is not None):
            raise ValueError("precio_invalido")
        if self.fin and self.inicio and self.fin <= self.inicio:
            raise ValueError("fechas_invalidas")
        if self.publicado and (not self.publico or self.estado != "activo"):
            raise ValueError("publicacion_invalida")
        if self.modalidad != "escalonado" and self.etapas:
            raise ValueError("etapas_solo_precio_escalonado")
        if len({item.integrante_id for item in self.participantes}) != len(self.participantes):
            raise ValueError("participantes_duplicados")
        if self.modalidad == "variable" and any(item.precio is None for item in self.participantes):
            raise ValueError("precio_individual_requerido")
        if self.modalidad != "variable" and any(item.precio is not None for item in self.participantes):
            raise ValueError("precio_invalido")
        return self


class FundTarget(BaseModel):
    edad_min: int | None = Field(default=None, ge=0, le=150)
    edad_max: int | None = Field(default=None, ge=0, le=150)
    generos: list[Literal["F", "M", "NR"]] = Field(default_factory=list, max_length=3)
    seleccion_individual: bool = False
    elegibles: list[Id] = Field(default_factory=list, max_length=10000)

    @model_validator(mode="after")
    def validate_target(self):
        if self.edad_min is not None and self.edad_max is not None and self.edad_min > self.edad_max:
            raise ValueError("edades_invalidas")
        if self.seleccion_individual and not self.elegibles:
            raise ValueError("elegibles_requeridos")
        return self


class FundParticipant(BaseModel):
    integrante_id: Id
    precio: Decimal | None = Field(default=None, gt=0)


class StageInput(BaseModel):
    id: Id | None = None
    nombre: Name
    inicio: AwareDatetime
    fin: AwareDatetime
    precio: Decimal = Field(gt=0)
    motivo: str | None = Field(default=None, max_length=1000)

    @model_validator(mode="after")
    def validate_stage(self):
        if self.fin <= self.inicio or (self.id is not None and not (self.motivo or "").strip()):
            raise ValueError("etapa_invalida")
        return self


class IndividualPriceChange(BaseModel):
    id: Id
    precio: Decimal = Field(gt=0)
    motivo: Reason


FundInput.model_rebuild()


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
    precios_individuales: list["FundParticipant"] = Field(default_factory=list, max_length=10000)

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
        if len({item.integrante_id for item in self.precios_individuales}) != len(self.precios_individuales):
            raise ValueError("precios_duplicados")
        if self.seleccion_individual and not set(self.inscritos_iniciales).issubset(self.elegibles):
            raise ValueError("inscrito_fuera_del_publico_objetivo")
        if self.recaudo_datos and self.recaudo_datos.estado != "activo":
            raise ValueError("recaudo_evento_debe_estar_activo")
        if self.recaudo_datos and (self.recaudo_datos.participantes or
                                   self.recaudo_datos.objetivo != FundTarget()):
            raise ValueError("objetivo_asociado_al_evento")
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
    precio: Decimal | None = Field(default=None, gt=0)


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
    return save_fund(data, request)


def fund_operations(connection, session, fund_id, data, creating):
    if data.modalidad == "escalonado":
        for stage in data.etapas:
            result = connection.execute("SELECT acceso.guardar_etapa_recaudo(%s,%s,%s,%s,%s,%s,%s,%s)",
                (session.huella, fund_id, stage.id, stage.nombre, stage.inicio, stage.fin,
                 stage.precio, stage.motivo)).fetchone()[0]
            if result < 0:
                raise HTTPException(422 if result in (-3, -5, -6) else 409, detail=f"etapa:{result}")
    if creating or data.objetivo is not None:
        result = connection.execute("SELECT acceso.guardar_objetivo_recaudo(%s,%s,%s)",
            (session.huella, fund_id, Jsonb(data.objetivo.model_dump(mode="json")))).fetchone()[0]
        if result != "ok":
            raise HTTPException(422, detail=result)
    for member in data.participantes:
        result = connection.execute("SELECT acceso.inscribir_recaudo(%s,%s,%s,%s)",
            (session.huella, fund_id, member.integrante_id, member.precio)).fetchone()[0]
        if result != "ok":
            raise HTTPException(409 if result == "ya_inscrito" else 422, detail=result)
    for item in data.precios_actualizados:
        result = connection.execute("SELECT acceso.precio_individual_recaudo(%s,%s,%s,%s,%s)",
            (session.huella, fund_id, item.id, item.precio, item.motivo)).fetchone()[0]
        if result != "ok":
            raise HTTPException(409 if result == "precio_bloqueado" else 422, detail=result)


def save_fund(data: FundInput, request: Request, fund_id: int | None = None):
    require_same_origin(request)
    session = session_for(request)
    if fund_id is None and data.modalidad == "escalonado" and not data.etapas:
        raise HTTPException(422, detail="etapas_requeridas")
    with psycopg.connect(**request.app.state.database) as connection:
        payload = Jsonb(data.model_dump(mode="json", exclude={"objetivo", "participantes", "etapas", "precios_actualizados"}))
        if fund_id is None:
            fund_id = connection.execute("SELECT acceso.crear_recaudo_evento(%s,%s)",
                (session.huella, payload)).fetchone()[0]
            if fund_id is None or fund_id < 0:
                raise HTTPException(422, detail="recaudo_invalido")
        else:
            result = connection.execute("SELECT acceso.editar_recaudo_gestion(%s,%s,%s)",
                (session.huella, fund_id, payload)).fetchone()[0]
            if result != "ok":
                raise HTTPException(404 if result == "inexistente" else 409, detail=result)
        fund_operations(connection, session, fund_id, data, request.method == "POST")
    return {"id": fund_id}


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
    return save_fund(data, request, fund_id)


class IndividualPrice(BaseModel):
    precio: Decimal = Field(gt=0)
    motivo: Reason


@fund_router.put("/participantes/{participant_id}/precio")
def update_individual_price(participant_id: RouteId, data: IndividualPrice, request: Request):
    return action(request, "SELECT acceso.precio_individual(%s,%s,%s,%s)",
                  (participant_id, data.precio, data.motivo),
                  {"denegado": 403, "inexistente": 404, "precio_bloqueado": 409, "precio_invalido": 422})


@fund_router.post("/{fund_id}/participantes", status_code=201)
def enroll_fund(fund_id: RouteId, data: FundParticipant, request: Request):
    return action(request, "SELECT acceso.inscribir_recaudo(%s,%s,%s,%s)",
                  (fund_id, data.integrante_id, data.precio),
                  {"denegado": 403, "inexistente": 404, "recaudo_no_disponible": 409,
                   "recaudo_asociado": 409, "integrante_no_elegible": 422,
                   "ya_inscrito": 409, "precio_invalido": 422})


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
    if event_id is None and data.recaudo_id is not None:
        raise HTTPException(422, detail="crear_recaudo_nuevo_para_evento")
    price_map = {item.integrante_id: item.precio for item in data.precios_individuales}
    if price_map and (not data.recaudo_datos or data.recaudo_datos.modalidad != "variable" or
                      not set(price_map).issubset(data.inscritos_iniciales)):
        raise HTTPException(422, detail="precio_individual_invalido")
    if (data.recaudo_datos and data.recaudo_datos.modalidad == "variable" and
            any(member_id not in price_map or price_map[member_id] is None
                for member_id in data.inscritos_iniciales)):
        raise HTTPException(422, detail="precio_individual_requerido")
    errors = {-1: 404, -2: 409, -3: 409, -4: 409, -5: 409, -6: 422}
    enrollment_errors = {"denegado": 403, "inexistente": 404, "evento_no_disponible": 409,
                         "integrante_no_elegible": 422, "ya_inscrito": 409,
                         "politica_invalida": 409, "sin_cupos": 409}
    with psycopg.connect(**request.app.state.database) as connection:
        fund_id = data.recaudo_id
        if data.autoinscripcion and (data.recaudo_datos and data.recaudo_datos.modalidad == "variable" or
                                     fund_id and connection.execute("SELECT acceso.modalidad_evento(%s,%s)",
                                        (session.huella, event_id)).fetchone()[0] == "variable"):
            raise HTTPException(422, detail="precio_individual_requiere_inscripcion_manual")
        if event_id is not None and fund_id is not None:
            current_fund = connection.execute("SELECT acceso.recaudo_evento_gestion(%s,%s)",
                (session.huella, event_id)).fetchone()[0]
            if current_fund != fund_id:
                raise HTTPException(422, detail="crear_recaudo_nuevo_para_evento")
        if data.recaudo_datos:
            if fund_id is None and data.recaudo_datos.modalidad == "escalonado" and not data.recaudo_datos.etapas:
                raise HTTPException(422, detail="etapas_requeridas")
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
            if data.recaudo_datos.modalidad == "escalonado":
                for stage in data.recaudo_datos.etapas:
                    result = connection.execute("SELECT acceso.guardar_etapa_recaudo(%s,%s,%s,%s,%s,%s,%s,%s)",
                        (session.huella, fund_id, stage.id, stage.nombre, stage.inicio, stage.fin,
                         stage.precio, stage.motivo)).fetchone()[0]
                    if result < 0:
                        raise HTTPException(422, detail=f"etapa:{result}")
            for item in data.recaudo_datos.precios_actualizados:
                result = connection.execute("SELECT acceso.precio_individual_recaudo(%s,%s,%s,%s,%s)",
                    (session.huella, fund_id, item.id, item.precio, item.motivo)).fetchone()[0]
                if result != "ok":
                    raise HTTPException(409 if result == "precio_bloqueado" else 422, detail=result)
        payload = data.model_dump(mode="json", exclude={"recaudo_datos", "precios_individuales"})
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
            if member_id in price_map:
                price_result = connection.execute("SELECT acceso.precio_inscrito_evento(%s,%s,%s,%s,%s)",
                    (session.huella, created, member_id, price_map[member_id],
                     "Precio individual al crear el evento")).fetchone()[0]
                if price_result != "ok":
                    raise HTTPException(422, detail=price_result)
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
    require_same_origin(request)
    session = session_for(request)
    with psycopg.connect(**request.app.state.database) as connection:
        fund_type = connection.execute("SELECT acceso.modalidad_evento(%s,%s)",
                                       (session.huella, event_id)).fetchone()[0]
        if fund_type == "variable" and data.precio is None:
            raise HTTPException(422, detail="precio_individual_requerido")
        if fund_type != "variable" and data.precio is not None:
            raise HTTPException(422, detail="precio_invalido")
        result = connection.execute("SELECT acceso.inscribir_evento(%s,%s,%s,%s)",
            (session.huella, event_id, data.integrante_id, data.motivo)).fetchone()[0]
        errors = {"denegado": 403, "inexistente": 404, "evento_no_disponible": 409,
                  "motivo_requerido": 422, "integrante_no_elegible": 422, "ya_inscrito": 409,
                  "politica_invalida": 409, "sin_cupos": 409}
        if result != "ok":
            raise HTTPException(errors.get(result, 409), detail=result)
        if data.precio is not None:
            result = connection.execute("SELECT acceso.precio_inscrito_evento(%s,%s,%s,%s,%s)",
                (session.huella, event_id, data.integrante_id, data.precio,
                 data.motivo or "Precio individual al inscribir")).fetchone()[0]
            if result != "ok":
                raise HTTPException(422, detail=result)
    return {"resultado": "ok"}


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
