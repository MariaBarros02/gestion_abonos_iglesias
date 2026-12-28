import asyncio
import logging
import os
from contextlib import asynccontextmanager, suppress
from pathlib import Path

import psycopg
from fastapi import FastAPI, Request, status
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel

from app.account_lifecycle import router as accounts_router
from app.analytics import router as analytics_router
from app.administration import router as admin_router
from app.auth import router as auth_router
from app.catalogs import router as catalogs_router
from app.codes import router as codes_router
from app.events import fund_router, public_router as public_events_router, router as events_router
from app.institution import router as institution_router
from app.imports import router as imports_router
from app.members import router as members_router
from app.member_portal import router as member_portal_router
from app.payments import router as payments_router
from app.minors import router as minors_router
from app.portal import router as portal_router
from app.self_registration import router as registration_router
from app.settings import Settings
from app.technical import router as technical_router


logger = logging.getLogger(__name__)


class ServiceStatus(BaseModel):
    status: str


def _conciliar_precios(database):
    # Mantenimiento interno sin crear abonos ni alterar los montos existentes.
    options = {**database, "options": "-c statement_timeout=15000"}
    with psycopg.connect(**options) as connection:
        return connection.execute(
            "SELECT acceso.conciliar_adquisiciones_escalonadas_seguro()"
        ).fetchone()[0]


async def _conciliacion_periodica(database):
    while True:
        try:
            count = await asyncio.to_thread(_conciliar_precios, database)
            if count:
                logger.info("Precios escalonados adquiridos automáticamente: %s", count)
        except Exception:
            logger.exception("No fue posible conciliar las etapas vigentes")
        await asyncio.sleep(60)


@asynccontextmanager
async def lifespan(app: FastAPI):
    # El dominio de Render se conoce al iniciar el contenedor; no incluye secretos.
    if os.getenv("RENDER_EXTERNAL_HOSTNAME") and not os.getenv("APP_BASE_URL"):
        os.environ["APP_BASE_URL"] = "https://" + os.environ["RENDER_EXTERNAL_HOSTNAME"]
    app.state.settings = Settings.from_env()
    # Render usa URL interna de PostgreSQL; Docker Compose conserva secretos montados.
    database_url = os.getenv("DATABASE_URL", "").strip()
    if database_url:
        if not database_url.startswith(("postgresql://", "postgres://")):
            raise RuntimeError("DATABASE_URL debe ser una URL de PostgreSQL.")
        app.state.database = {
            "conninfo": database_url, "connect_timeout": 5,
            "options": "-c statement_timeout=3000",
        }
    else:
        password = Path(os.environ["DB_PASSWORD_FILE"]).read_text().rstrip("\r\n")
        if not password:
            raise RuntimeError("El secreto de PostgreSQL está vacío.")
        app.state.database = {
            "host": os.environ["DB_HOST"],
            "port": int(os.environ["DB_PORT"]),
            "dbname": os.environ["DB_NAME"],
            "user": os.environ["DB_USER"],
            "password": password,
            "connect_timeout": 2,
            "options": "-c statement_timeout=1000",
        }
    task = asyncio.create_task(_conciliacion_periodica(app.state.database))
    try:
        yield
    finally:
        task.cancel()
        with suppress(asyncio.CancelledError):
            await task


app = FastAPI(
    title="Gestión de abonos",
    version="0.1.0",
    lifespan=lifespan,
    docs_url="/api/docs",
    openapi_url="/api/openapi.json",
    redoc_url=None,
)

app.include_router(portal_router)
app.include_router(auth_router)
app.include_router(admin_router)
app.include_router(accounts_router)
app.include_router(minors_router)
app.include_router(catalogs_router)
app.include_router(technical_router)
app.include_router(institution_router)
app.include_router(members_router)
app.include_router(member_portal_router)
app.include_router(payments_router)
app.include_router(analytics_router)
app.include_router(imports_router)
app.include_router(codes_router)
app.include_router(events_router)
app.include_router(fund_router)
app.include_router(public_events_router)
app.include_router(registration_router)


@app.middleware("http")
async def prevent_api_caching(request: Request, call_next):
    response = await call_next(request)
    response.headers["Cache-Control"] = "no-store"
    if os.getenv("RENDER_SERVE_FRONTEND") == "true":
        response.headers["Content-Security-Policy"] = (
            "default-src 'self'; "
            "script-src 'self' https://challenges.cloudflare.com; "
            "img-src 'self' data:; "
            "frame-src https://challenges.cloudflare.com; "
            "connect-src 'self' https://challenges.cloudflare.com; "
            "style-src 'self'; base-uri 'self'; object-src 'none'; "
            "frame-ancestors 'none'; form-action 'self'"
        )
        if request.url.path == "/api/docs":
            response.headers["Content-Security-Policy"] = (
                "default-src 'self'; script-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net; "
                "style-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net; "
                "img-src 'self' data: https://cdn.jsdelivr.net; "
                "base-uri 'self'; object-src 'none'; frame-ancestors 'none'; form-action 'self'"
            )
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "no-referrer"
        response.headers["X-Frame-Options"] = "DENY"
    if request.url.path.startswith("/api/v1/public/mis-aportes"):
        response.headers["X-Robots-Tag"] = "noindex, nofollow, noarchive"
    return response


@app.exception_handler(RequestValidationError)
async def validation_error(_request: Request, error: RequestValidationError):
    details = [
        {key: issue[key] for key in ("loc", "msg", "type")}
        for issue in error.errors()
    ]
    return JSONResponse(status_code=422, content={"detail": details})


@app.exception_handler(psycopg.Error)
async def database_error(_request: Request, error: psycopg.Error):
    # Distinguir desconexiones de fallos de consultas/validación.
    # No revelar SQL, nombres de tablas ni parámetros al cliente.
    sqlstate = error.sqlstate or ""
    logger.error("Error PostgreSQL: tipo=%s sqlstate=%s", type(error).__name__, sqlstate or "unknown")
    if isinstance(error, (psycopg.OperationalError, psycopg.InterfaceError)) or sqlstate.startswith("08") or sqlstate in {"53300", "57P01", "57P02", "57P03", "57014"}:
        code, detail = status.HTTP_503_SERVICE_UNAVAILABLE, "Base de datos temporalmente no disponible."
    elif sqlstate.startswith("23"):
        code, detail = status.HTTP_409_CONFLICT, "El registro entra en conflicto con datos existentes."
    elif sqlstate.startswith("22"):
        code, detail = status.HTTP_422_UNPROCESSABLE_ENTITY, "Los datos enviados no cumplen las validaciones requeridas."
    else:
        code, detail = status.HTTP_500_INTERNAL_SERVER_ERROR, "No fue posible procesar la operación. Contacta con soporte."
    return JSONResponse(status_code=code, content={"detail": detail})


@app.get("/api/health", response_model=ServiceStatus)
def health() -> ServiceStatus:
    return ServiceStatus(status="ok")


@app.get(
    "/api/ready",
    response_model=ServiceStatus,
    responses={503: {"description": "Base de datos no disponible"}},
)
def readiness(request: Request) -> ServiceStatus:
    with psycopg.connect(**request.app.state.database) as connection:
        connection.execute("SELECT 1").fetchone()
    return ServiceStatus(status="ready")

# Despliegue Render Free: la UI y la API comparten origen para cookies SameSite
# y validación anti-CSRF. Se habilita sólo al construir el contenedor especial.
if os.getenv("RENDER_SERVE_FRONTEND") == "true":
    from app.render_static import add_static_ui
    add_static_ui(app, os.getenv("RENDER_STATIC_DIR", "/app/frontend-dist"))
