import base64
import binascii
from typing import Annotated

import psycopg
from fastapi import APIRouter, HTTPException, Request
from psycopg.types.json import Jsonb
from typing import Literal
from pydantic import BaseModel, Field, StringConstraints

from app.auth import require_roles, require_same_origin


router = APIRouter(prefix="/api/v1/admin/institucion", tags=["Configuración institucional"])
Contact = Annotated[str, StringConstraints(strip_whitespace=True, max_length=254)]
Color = Annotated[str, StringConstraints(pattern=r"^#[0-9a-fA-F]{6}$")]
Schedule = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=200)]


class Institution(BaseModel):
    nombre: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=160)]
    direccion: Contact | None = None
    correo: Annotated[Contact, StringConstraints(pattern=r"^[^@\s]+@[^@\s]+\.[^@\s]+$")] | None = None
    telefono: Contact | None = None
    horarios: list[Schedule] = Field(max_length=20)
    color_principal: Color | None = None
    color_secundario: Color | None = None


class InstitutionInformation(BaseModel, extra="forbid"):
    nombre: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=160)]
    direccion: Contact | None = None
    correo: Annotated[Contact, StringConstraints(pattern=r"^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$")] | None = None
    telefono: Contact | None = None


class InstitutionHours(BaseModel, extra="forbid"):
    horarios: list[Schedule] = Field(max_length=20)


class InstitutionColors(BaseModel, extra="forbid"):
    color_principal: Color | None
    color_secundario: Color | None


class Logo(BaseModel):
    datos: str | None = Field(default=None, max_length=2_666_668)


def image_type(raw: bytes) -> str:
    if raw.startswith(b"\x89PNG\r\n\x1a\n") and raw.endswith(b"IEND\xaeB\x60\x82"):
        return "image/png"
    if raw.startswith(b"\xff\xd8\xff") and raw.endswith(b"\xff\xd9"):
        return "image/jpeg"
    if len(raw) >= 20 and raw.startswith(b"RIFF") and raw[8:12] == b"WEBP":
        if int.from_bytes(raw[4:8], "little") == len(raw) - 8:
            return "image/webp"
    raise HTTPException(422, detail="logo_invalido")


@router.put("", response_model=Institution)
def save_institution(data: Institution, request: Request):
    require_same_origin(request)
    session = require_roles(request, "pastoral")
    contact = {key: getattr(data, key) or None for key in ("direccion", "correo", "telefono")}
    colors = {"principal": data.color_principal, "secundario": data.color_secundario}
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute(
            "SELECT acceso.guardar_institucion(%s, %s, %s, %s, %s)",
            (session.huella, data.nombre, Jsonb(contact), Jsonb([{"texto": row} for row in data.horarios]), Jsonb(colors)),
        ).fetchone()[0]
        if not result:
            raise HTTPException(403, detail="rol_no_permitido")
    return data


@router.patch("/{seccion}")
def save_section(seccion: Literal["informacion", "horarios", "colores"],
                 data: InstitutionInformation | InstitutionHours | InstitutionColors, request: Request):
    require_same_origin(request)
    session = require_roles(request, "pastoral")
    expected = {"informacion": InstitutionInformation, "horarios": InstitutionHours, "colores": InstitutionColors}
    if not isinstance(data, expected[seccion]):
        raise HTTPException(422, detail="seccion_invalida")
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute(
            "SELECT acceso.actualizar_institucion_seccion(%s,%s,%s)",
            (session.huella, seccion, Jsonb(data.model_dump(mode="json"))),
        ).fetchone()[0]
        if result != "ok":
            raise HTTPException(403 if result == "denegado" else 409, detail=result)
    return {"estado": "guardado", "seccion": seccion}


@router.put("/logo", status_code=204)
def save_logo(data: Logo, request: Request):
    require_same_origin(request)
    session = require_roles(request, "pastoral")
    mime, content = None, None
    if data.datos is not None:
        try:
            content = base64.b64decode(data.datos, validate=True)
        except (binascii.Error, ValueError):
            raise HTTPException(422, detail="logo_invalido") from None
        if len(content) > 2_000_000:
            raise HTTPException(422, detail="logo_invalido")
        mime = image_type(content)
    with psycopg.connect(**request.app.state.database) as connection:
        result = connection.execute(
            "SELECT acceso.guardar_logo(%s, %s, %s)", (session.huella, mime, content),
        ).fetchone()[0]
        if result != "ok":
            raise HTTPException(403 if result == "denegado" else 409, detail=result)
