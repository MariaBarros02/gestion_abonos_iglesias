"""Servir Vue/Vite junto a FastAPI sólo en el despliegue unificado Render."""
from pathlib import Path

from fastapi import FastAPI
from starlette.exceptions import HTTPException
from starlette.responses import FileResponse, Response
from starlette.staticfiles import StaticFiles


class PublicSPA(StaticFiles):
    async def __call__(self, scope, receive, send):
        # La API jamás debe resolverse como documento HTML del frontend.
        if scope.get("type") == "http" and scope.get("path", "").startswith("/api/"):
            response = Response(status_code=404)
            await response(scope, receive, send)
            return
        await super().__call__(scope, receive, send)

    async def lookup_spa(self, scope):
        return FileResponse(self.directory + "/index.html", media_type="text/html")

    async def get_response(self, path, scope):
        route = "/" + path.lstrip("/")
        try:
            return await super().get_response(path, scope)
        except HTTPException as exc:
            if exc.status_code == 404 and scope["method"] in {"GET", "HEAD"} and (
                route in {"/admin", "/activar-cuenta", "/restablecer-contrasena"}
                or route.startswith("/admin/")
            ):
                return await self.lookup_spa(scope)
            raise


def add_static_ui(app: FastAPI, directory: str) -> None:
    root = Path(directory)
    if not (root / "index.html").is_file():
        raise RuntimeError("No existe el frontend compilado para Render.")
    app.mount("/", PublicSPA(directory=str(root), html=True), name="frontend")
