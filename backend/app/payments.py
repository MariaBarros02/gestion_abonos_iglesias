"""Operaciones RF-041–RF-047; la autorización y atomicidad residen en PostgreSQL."""
from datetime import date, datetime
from zoneinfo import ZoneInfo
from decimal import Decimal
from typing import Literal

import psycopg
from fastapi import APIRouter, HTTPException, Request
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field, model_validator

from app.auth import require_roles, require_same_origin

router = APIRouter(prefix="/api/v1/admin/abonos", tags=["Abonos"])


class MovimientoInput(BaseModel):
    accion: Literal["registrar", "anular", "corregir", "devolver", "trasladar"] = "registrar"
    recaudo_id: int | None = Field(default=None, gt=0)
    participante_id: int | None = Field(default=None, gt=0)
    origen_id: int | None = Field(default=None, gt=0)
    destino_id: int | None = Field(default=None, gt=0)
    monto: Decimal = Field(gt=0, max_digits=18, decimal_places=2)
    nuevo_monto: Decimal | None = Field(default=None, gt=0, max_digits=18, decimal_places=2)
    medio_id: int = Field(gt=0)
    tipo_pagador: Literal["integrante", "externo", "anonimo"] | None = None
    pagador_id: int | None = Field(default=None, gt=0)
    pagador_externo: str | None = Field(default=None, max_length=200)
    precision_recepcion: Literal["EXACT", "DATE_ONLY"] = "EXACT"
    recepcion_original: datetime | None = None
    fecha_recepcion: date | None = None
    referencia: str | None = Field(default=None, max_length=200)
    notas: str | None = Field(default=None, max_length=2000)
    sin_cupo: bool = False
    motivo: str | None = Field(default=None, max_length=1000)

    @model_validator(mode="after")
    def reglas(self):
        if self.accion == "registrar":
            if self.recaudo_id is None or self.tipo_pagador is None:
                raise ValueError("recaudo_y_pagador_requeridos")
            if (self.precision_recepcion == "EXACT" and self.recepcion_original is None) or (
                self.precision_recepcion == "DATE_ONLY" and
                (self.fecha_recepcion is None or self.recepcion_original is not None)
            ):
                raise ValueError("recepcion_invalida")
            if self.tipo_pagador == "integrante" and self.pagador_id is None:
                raise ValueError("pagador_requerido")
            if self.tipo_pagador == "externo" and not (self.pagador_externo or "").strip():
                raise ValueError("pagador_externo_requerido")
        else:
            if self.origen_id is None or not (self.motivo or "").strip():
                raise ValueError("origen_y_motivo_requeridos")
            if self.accion == "trasladar" and self.destino_id is None:
                raise ValueError("destino_requerido")
        if self.sin_cupo and not (self.motivo or "").strip():
            raise ValueError("justificacion_requerida")
        return self


@router.get("/catalogos")
def catalogos(request: Request):
    session = require_roles(request, "pastoral", "operador")
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute("SELECT acceso.catalogos_abonos(%s)", (session.huella,)).fetchone()[0]
    if result is None:
        raise HTTPException(403, detail="denegado")
    return result


@router.get("/movimientos")
def listar_movimientos(request: Request, limite: int = 30, offset: int = 0, q: str = ""):
    session = require_roles(request, "pastoral", "operador")
    if not 1 <= limite <= 100 or offset < 0 or len(q) > 200:
        raise HTTPException(422, detail="paginacion_o_busqueda_invalida")
    with psycopg.connect(**request.app.state.database) as connection:
        return connection.execute(
            "SELECT acceso.buscar_movimientos_abonos(%s,%s,%s,%s)",
            (session.huella, limite, offset, q),
        ).fetchone()[0]


@router.post("/operaciones", status_code=201)
def operar(data: MovimientoInput, request: Request):
    require_same_origin(request)
    session = require_roles(request, "pastoral", "operador")
    with psycopg.connect(**request.app.state.database) as connection:
        payload = data.model_dump(mode="json", exclude_none=True)
        if data.recepcion_original is not None and data.recepcion_original.tzinfo is None:
            # El datetime-local representa la hora de la instancia, no la zona del navegador.
            catalogs = connection.execute(
                "SELECT acceso.catalogos_abonos(%s)", (session.huella,)
            ).fetchone()[0]
            zone = ZoneInfo(catalogs["zona"])
            payload["recepcion_original"] = data.recepcion_original.replace(tzinfo=zone).isoformat()
        result = connection.execute(
            "SELECT acceso.operar_abono(%s,%s,%s)",
            (session.huella, data.accion, Jsonb(payload)),
        ).fetchone()[0]
        if result.get("error"):
            raise HTTPException(403 if result["error"] == "denegado" else 409, detail=result["error"])
    return result
