from datetime import date
from typing import Annotated, Literal
from uuid import UUID

import psycopg
from fastapi import APIRouter, HTTPException, Path, Query, Request
from psycopg.rows import dict_row
from pydantic import AwareDatetime, BaseModel, JsonValue, StringConstraints

from app.auth import require_roles, require_same_origin
from app.portal import Limite, Offset, Pagina, PaginaConTotal, PoliticaPublica, paginate


router = APIRouter(prefix="/api/v1/admin", tags=["Administración"])
TipoPublicacion = Literal["eventos", "recaudos"]


class Visibilidad(BaseModel):
    publico: bool
    publicado: bool


class PublicacionAdministrada(Visibilidad):
    id: int
    nombre: str
    estado: str


class EntradaAuditoria(BaseModel):
    id: int
    actor_id: int | None
    rol: str
    fecha: AwareDatetime
    modulo: str
    accion: str
    entidad: str
    entidad_id: str | None
    antes: JsonValue
    despues: JsonValue
    motivo: str | None
    origen: str
    resultado: str
    correlacion: UUID
    actor_nombre: str | None = None


def require_pastoral(request: Request):
    return require_roles(request, "pastoral")


@router.get("/publicaciones/{tipo}", response_model=Pagina[PublicacionAdministrada])
def publications(tipo: TipoPublicacion, request: Request, limite: Limite = 20, offset: Offset = 0):
    session = require_pastoral(request)
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        rows = connection.execute(
            "SELECT * FROM acceso.listar_publicaciones(%s, %s, %s, %s)",
            (session.huella, tipo, limite + 1, offset),
        ).fetchall()
    return paginate(rows, limite, offset)


@router.patch("/publicaciones/{tipo}/{publicacion_id}", response_model=Visibilidad)
def change_publication(
    tipo: TipoPublicacion, publicacion_id: Annotated[int, Path(gt=0, le=2**63 - 1)],
    changes: Visibilidad, request: Request,
):
    require_same_origin(request)
    session = require_pastoral(request)
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute(
            "SELECT acceso.cambiar_publicacion(%s, %s, %s, %s, %s)",
            (session.huella, tipo, publicacion_id, changes.publico, changes.publicado),
        ).fetchone()[0]
        if result != "ok":
            status_code = {"inexistente": 404, "no_publicable": 409, "denegado": 403}[result]
            raise HTTPException(status_code, detail=result)
    return changes


@router.get("/auditoria/acciones", response_model=list[str])
def audit_actions(request: Request):
    session = require_pastoral(request)
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        rows = connection.execute("SELECT * FROM acceso.acciones_auditoria(%s)", (session.huella,)).fetchall()
    return [row["accion"] for row in rows]


@router.get("/auditoria", response_model=PaginaConTotal[EntradaAuditoria])
def audit(
    request: Request, limite: Limite = 10, offset: Offset = 0,
    desde: date | None = None, hasta: date | None = None,
    usuario: str = Query(default="", max_length=120),
    accion: str = Query(default="", max_length=120),
    origen: str = Query(default="", max_length=120),
):
    if desde and hasta and desde > hasta:
        raise HTTPException(422, detail="intervalo_fechas_invalido")
    session = require_pastoral(request)
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        rows = connection.execute(
            "SELECT * FROM acceso.filtrar_auditoria(%s, %s, %s, %s, %s, %s, %s, %s, %s)",
            (session.huella, desde, hasta, usuario.strip(), accion.strip(), origen.strip(),
             request.app.state.settings.timezone, limite + 1, offset),
        ).fetchall()
    with psycopg.connect(**request.app.state.database) as connection:
        total = connection.execute(
            "SELECT acceso.total_auditoria(%s,%s,%s,%s,%s,%s,%s)",
            (session.huella, desde, hasta, usuario.strip(), accion.strip(), origen.strip(),
             request.app.state.settings.timezone),
        ).fetchone()[0]
    return {**paginate(rows, limite, offset), "total": total}


class NuevaPolitica(BaseModel):
    version: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=80)]
    contenido: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=50_000)]


class PoliticaAdministrada(PoliticaPublica):
    id: int
    autor_id: int


@router.get("/politicas-privacidad", response_model=Pagina[PoliticaAdministrada])
def list_privacy_policies(request: Request, limite: Limite = 10, offset: Offset = 0):
    session = require_pastoral(request)
    with psycopg.connect(**request.app.state.database, row_factory=dict_row) as connection:
        rows = connection.execute(
            "SELECT * FROM acceso.listar_politicas(%s, %s, %s)",
            (session.huella, limite + 1, offset),
        ).fetchall()
    return paginate(rows, limite, offset)


@router.post("/politicas-privacidad", status_code=201)
def publish_privacy_policy(data: NuevaPolitica, request: Request):
    require_same_origin(request)
    session = require_pastoral(request)
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute(
            "SELECT acceso.publicar_politica(%s, %s, %s)",
            (session.huella, data.version, data.contenido),
        ).fetchone()[0]
        if result != "ok":
            raise HTTPException(409 if result == "version_existente" else 403, detail=result)
    return {"version": data.version}
