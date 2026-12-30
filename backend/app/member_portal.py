"""Portal de consulta financiera individual, aislado de credenciales administrativas."""
import hashlib
import secrets
import re
from datetime import date

import psycopg
from fastapi import APIRouter, HTTPException, Query, Request, Response
from pydantic import BaseModel, Field, SecretStr, field_validator

from app.auth import require_same_origin, secure_cookie
from app.analytics import precise_json, response_json
from app.captcha import CaptchaAction, require_captcha

router = APIRouter(prefix="/api/v1/public/mis-aportes", tags=["Consulta de integrantes"])
COOKIE = "abonos_consulta_integrante"
TOKEN = re.compile(r"[A-Za-z0-9_-]{43}")
ERROR_IDENTIDAD = "No fue posible realizar la consulta con la información proporcionada. Verifica los datos o comunícate con la administración de la iglesia."


class Identity(BaseModel):
    tipo_documento_id: int = Field(gt=0)
    documento: str = Field(min_length=1, max_length=80)
    captcha: SecretStr = Field(min_length=1, max_length=2048)
    codigo_menor: SecretStr | None = None

    @field_validator("codigo_menor")
    @classmethod
    def validar_codigo_menor(cls, value: SecretStr | None) -> SecretStr | None:
        # Los validadores de cadenas de Field(pattern=...) no son compatibles
        # con SecretStr en Pydantic v2: validar su contenido sin exponerlo.
        if value is not None and not re.fullmatch(r"[A-Z0-9]{6,32}", value.get_secret_value()):
            raise ValueError("codigo_menor_invalido")
        return value


def enabled(request: Request):
    if not request.app.state.settings.public_query_enabled:
        raise HTTPException(404, detail="consulta_no_habilitada")


def token_hash(request: Request) -> str | None:
    value = request.cookies.get(COOKIE, "")
    return hashlib.sha256(value.encode()).hexdigest() if TOKEN.fullmatch(value) else None


def check_session(request: Request) -> str:
    enabled(request)
    fingerprint = token_hash(request)
    if fingerprint is None:
        raise HTTPException(401, detail="consulta_requerida")
    return fingerprint


def blocked():
    raise HTTPException(401, detail="consulta_expirada")


def result_or_expired(callback):
    try:
        return callback()
    except psycopg.Error as exc:
        if exc.sqlstate == "42501":
            blocked()
        raise


@router.get("/configuracion")
def config(request: Request):
    settings = request.app.state.settings
    with psycopg.connect(**request.app.state.database) as conn:
        types = conn.execute(
            "SELECT id,nombre FROM portal.catalogos_registro WHERE tipo='documento' ORDER BY nombre"
        ).fetchall()
    return {
        "habilitado": settings.public_query_enabled and settings.captcha_enabled,
        "sitio": settings.captcha_site_key if settings.public_query_enabled else None,
        "tipos_documento": [{"id":row[0],"nombre":row[1]} for row in types],
        "tiempo_inactividad_segundos": 600,
    }


@router.post("/identificar")
def identify(data: Identity, request: Request, response: Response):
    enabled(request)
    require_same_origin(request)
    settings = request.app.state.settings
    # Un CAPTCHA válido no demuestra identidad: la función permanece bajo
    # feature flag y requiere evaluación formal antes de producción.
    require_captcha(settings, data.captcha.get_secret_value(), CaptchaAction.CONSULTA_ABONOS)
    token = secrets.token_urlsafe(32)
    hash_ = hashlib.sha256(token.encode()).hexdigest()
    with psycopg.connect(**request.app.state.database) as conn:
        if data.codigo_menor is not None:
            code_hash = hashlib.sha256(data.codigo_menor.get_secret_value().encode()).hexdigest()
            ok = conn.execute("SELECT acceso.abrir_consulta_menor(%s,%s,%s,%s,%s)",
                (hash_, data.tipo_documento_id, data.documento, code_hash, settings.minor_age)).fetchone()[0]
        else:
            ok = conn.execute("SELECT acceso.abrir_consulta_integrante(%s,%s,%s,%s)",
                (hash_, data.tipo_documento_id, data.documento, settings.minor_age)).fetchone()[0]
    if not ok:
        raise HTTPException(401, detail=ERROR_IDENTIDAD)
    response.set_cookie(COOKIE,token,httponly=True,
        secure=secure_cookie(request),samesite="strict",path="/api/v1/public/mis-aportes")
    return {"autorizado":True,"inactividad_segundos":600}


@router.get("/sesion")
def session(request: Request):
    fingerprint = check_session(request)
    def query():
        with psycopg.connect(**request.app.state.database) as conn:
            precise_json(conn)
            return conn.execute("SELECT acceso.sesion_consulta_integrante(%s)",(fingerprint,)).fetchone()[0]
    return response_json(result_or_expired(query))


@router.get("/resumen")
def summary(request: Request):
    fingerprint = check_session(request)
    def query():
        with psycopg.connect(**request.app.state.database) as conn:
            precise_json(conn)
            return conn.execute("SELECT acceso.resumen_consulta_integrante(%s)",(fingerprint,)).fetchone()[0]
    return response_json(result_or_expired(query))


@router.get("/movimientos")
def movements(request: Request,
              seccion: str = Query(pattern="^(abonos|entregados|recibidos)$"),
              desde: date | None = None, hasta: date | None = None,
              q: str = Query(default="", max_length=120),
              tipo: str = Query(default="", pattern="^(|abono|anulacion|devolucion|traslado_salida|traslado_entrada)$"),
              recaudo: int | None = Query(default=None, gt=0),
              limite: int = Query(default=10, ge=1, le=10),
              offset: int = Query(default=0, ge=0, le=1000000)):
    fingerprint = check_session(request)
    if desde is not None and hasta is not None and desde > hasta:
        raise HTTPException(422,detail="periodo_invalido")
    def query():
        with psycopg.connect(**request.app.state.database) as conn:
            precise_json(conn)
            return conn.execute(
                "SELECT acceso.movimientos_consulta_integrante(%s,%s,%s,%s,%s,%s,%s,%s,%s)",
                (fingerprint,seccion,desde,hasta,q,tipo,recaudo,limite,offset)
            ).fetchone()[0]
    return response_json(result_or_expired(query))


@router.get("/historial")
def unified_history(request: Request,
                    desde: date | None = None, hasta: date | None = None,
                    q: str = Query(default="", max_length=120),
                    tipo: str = Query(default="", pattern="^(|abono|anulacion|devolucion|traslado_salida|traslado_entrada)$"),
                    naturaleza: str = Query(default="", pattern="^(|propio|recibido|para_otros|voluntario)$"),
                    limite: int = Query(default=10, ge=1, le=10),
                    offset: int = Query(default=0, ge=0, le=1000000)):
    fingerprint = check_session(request)
    if desde is not None and hasta is not None and desde > hasta:
        raise HTTPException(422, detail="periodo_invalido")
    def query():
        with psycopg.connect(**request.app.state.database) as conn:
            precise_json(conn)
            return conn.execute(
                "SELECT acceso.movimientos_unificados_integrante(%s,%s,%s,%s,%s,%s,%s,%s)",
                (fingerprint,desde,hasta,q,tipo,naturaleza,limite,offset)
            ).fetchone()[0]
    return response_json(result_or_expired(query))


@router.get("/compromisos/{participante_id}/movimientos")
def commitment_movements(request: Request, participante_id: int,
                         limite: int = Query(default=10, ge=1, le=10),
                         offset: int = Query(default=0, ge=0, le=1000000)):
    fingerprint=check_session(request)
    if participante_id<1:
        raise HTTPException(404,detail="no_disponible")
    def query():
        with psycopg.connect(**request.app.state.database) as conn:
            precise_json(conn)
            return conn.execute(
                "SELECT acceso.detalle_movimientos_compromiso(%s,%s,%s,%s)",
                (fingerprint,participante_id,limite,offset)).fetchone()[0]
    return response_json(result_or_expired(query))


@router.post("/salir",status_code=204)
def logout(request: Request,response: Response):
    enabled(request)
    require_same_origin(request)
    fingerprint=token_hash(request)
    if fingerprint:
        with psycopg.connect(**request.app.state.database) as conn:
            conn.execute("SELECT acceso.cerrar_consulta_integrante(%s)",(fingerprint,))
    response.delete_cookie(COOKIE,httponly=True,secure=secure_cookie(request),
        samesite="strict",path="/api/v1/public/mis-aportes")
