"""Consultas administrativas de movimientos; escrituras financieras pendientes de validación transaccional."""
import psycopg
from fastapi import APIRouter, Request
from app.auth import require_roles

router = APIRouter(prefix="/api/v1/admin/abonos", tags=["Abonos"])

@router.get("/movimientos")
def listar_movimientos(request: Request, limite: int = 30, offset: int = 0):
    """RF-041: historial paginado para Pastoral y Operador; nunca expone movimientos al público."""
    session = require_roles(request, "pastoral", "operador")
    if not 1 <= limite <= 100 or offset < 0:
        from fastapi import HTTPException
        raise HTTPException(422, detail="paginacion_invalida")
    with psycopg.connect(**request.app.state.database) as connection:
        return connection.execute(
            "SELECT acceso.listar_movimientos_abonos(%s,%s,%s)",
            (session.huella, limite, offset),
        ).fetchone()[0]
