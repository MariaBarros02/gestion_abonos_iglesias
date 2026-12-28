#!/usr/bin/env python3
"""Migraciones transaccionales con marcador + checksum para prototipo Render Free.

No ejecuta truncados, seeds, limpiezas ni scripts de desarrollo.
Sólo aplica el esquema inicial a una base vacía y migraciones numeradas nuevas.
"""
import hashlib
import os
import re
import sys
import time
from pathlib import Path

import psycopg

ROOT = Path(__file__).resolve().parents[1] / "database"
BASE = [ROOT / "20-schema-v1.sql", ROOT / "30-public-portal.sql"]
MIGRATIONS = sorted((ROOT / "migrations").glob("[0-9][0-9][0-9]-*.sql"))
LOCK = 92177401


def normalize(script: str, name: str) -> str:
    if name == "30-public-portal.sql":
        # La cuenta de Render no es propietaria de la base de mantenimiento postgres.
        script = script.replace(
            "REVOKE CONNECT, TEMP ON DATABASE postgres FROM PUBLIC;", ""
        )
    # Ejecutar el DDL y su checkpoint en una única transacción externa.
    script, start_count = re.subn(r"(?m)^BEGIN;\s*$", "", script, count=1)
    end = script.rfind("\nCOMMIT;")
    if start_count != 1 or end == -1 or script[end + len("\nCOMMIT;"):].strip():
        raise RuntimeError(f"Formato de transacción no soportado: {name}")
    return script[:end]


def migrate():
    url = os.environ["DATABASE_URL"]
    if not url.startswith(("postgresql://", "postgres://")):
        raise RuntimeError("DATABASE_URL no es una URL PostgreSQL.")
    if not MIGRATIONS:
        raise RuntimeError("No hay migraciones para aplicar.")
    for attempt in range(8):
        try:
            with psycopg.connect(url, autocommit=True, connect_timeout=5) as conn:
                # Sólo una instancia realiza migraciones, incluso durante un redeploy.
                conn.execute("SELECT pg_advisory_lock(%s)", (LOCK,))
                try:
                    conn.execute("""CREATE TABLE IF NOT EXISTS public.abonos_migracion_render (
                        nombre text PRIMARY KEY,
                        checksum text NOT NULL,
                        aplicada timestamptz NOT NULL DEFAULT clock_timestamp()
                    )""")
                    applied = dict(conn.execute(
                        "SELECT nombre, checksum FROM public.abonos_migracion_render"
                    ).fetchall())
                    if not applied and conn.execute(
                        "SELECT to_regnamespace('iglesia')"
                    ).fetchone()[0] is not None:
                        raise RuntimeError(
                            "Existe esquema iglesia sin historial Render: "
                            "no inicializar sobre una base ya utilizada."
                        )
                    for file in [*BASE, *MIGRATIONS]:
                        raw = file.read_text(encoding="utf-8")
                        digest = hashlib.sha256(raw.encode("utf-8")).hexdigest()
                        if file.name in applied:
                            if applied[file.name] != digest:
                                raise RuntimeError(f"Migración aplicada cambió: {file.name}")
                            continue
                        if file.name == BASE[0].name and BASE[1].name in applied:
                            raise RuntimeError("El orden de los scripts base está alterado.")
                        if file.name == BASE[1].name and BASE[0].name not in applied:
                            raise RuntimeError("Primero debe existir el esquema base.")
                        sql = normalize(raw, file.name)
                        # Multi-statement execution is intentionally unparameterized;
                        # sources are version-controlled SQL bundled at build time.
                        quoted = "'" + file.name.replace("'", "''") + "'"
                        checksum = "'" + digest + "'"
                        try:
                            conn.execute(
                                "BEGIN;\n" + sql +
                                "\nRESET search_path;\nINSERT INTO public.abonos_migracion_render(nombre,checksum) VALUES (" +
                                quoted + "," + checksum + ");\nCOMMIT;"
                            )
                        except Exception:
                            conn.execute("ROLLBACK;")
                            raise
                        # La misma ejecución debe reconocer el DDL base recién confirmado.
                        # Sin actualizar este mapa, el primer arranque falla después de
                        # 20-schema-v1.sql y sólo avanza en un segundo intento.
                        applied[file.name] = digest
                        print(f"Migración aplicada: {file.name}", flush=True)
                finally:
                    conn.execute("SELECT pg_advisory_unlock(%s)", (LOCK,))
            return
        except psycopg.OperationalError:
            if attempt == 7:
                raise
            time.sleep(min(15, 2 ** attempt))


if __name__ == "__main__":
    try:
        migrate()
    except Exception as exc:
        print(f"Error de migraciones Render: {exc.__class__.__name__}: {exc}", file=sys.stderr)
        sys.exit(1)
