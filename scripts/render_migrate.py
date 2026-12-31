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


def known_legacy_checksums(name: str, raw: str) -> set[str]:
    """Three historical, successfully deployable revisions of migration 056.

    A narrowly scoped compatibility path: verify the exact Git blob of the
    reviewed current SQL, reconstruct the prior *version-controlled* texts
    and compare their SHA-256 with the checkpoint recorded in PostgreSQL.
    Never trust a generic mismatch, modify the checkpoint, or rerun old DDL.
    Future edits to 056 do not silently inherit this exception.
    """
    if name != "056-codigos-consulta-financiera-menores.sql":
        return set()
    raw_bytes = raw.encode("utf-8")
    git_blob = hashlib.sha1(
        b"blob " + str(len(raw_bytes)).encode("ascii") + b"\0" + raw_bytes
    ).hexdigest()
    if git_blob != "19e33e1db0966195bb16b50808e1313f49178ebe":
        return set()

    previous = raw.replace("CREATE TABLE IF NOT EXISTS iglesia.", "CREATE TABLE iglesia.")
    previous = previous.replace("CREATE INDEX IF NOT EXISTS ", "CREATE INDEX ")
    old_approval = """         AND v.resultado='aprobado'
         AND coalesce(v.comprobada_representacion,false)
         AND coalesce(v.comprobada_autorizacion,false)
         AND c.id=(SELECT c2.id FROM iglesia.consentimiento c2
                   WHERE c2.integrante_id=i.id ORDER BY c2.fecha DESC,c2.id DESC LIMIT 1)"""
    secured_approval = """         AND c.id=(SELECT c2.id FROM iglesia.consentimiento c2
                   WHERE c2.integrante_id=i.id ORDER BY c2.fecha DESC,c2.id DESC LIMIT 1)
         AND v.id=(SELECT v2.id FROM iglesia.validacion_menor v2
                   WHERE v2.consentimiento_id=c.id ORDER BY v2.fecha DESC,v2.id DESC LIMIT 1)
         AND v.resultado='aprobado'
         AND coalesce(v.comprobada_representacion,false)
         AND coalesce(v.comprobada_autorizacion,false)"""
    if previous.count(secured_approval) != 1:
        return set()
    historic = previous.replace(secured_approval, old_approval)
    return {
        # 056's very first published, valid SQL (commit cc7fe7f7).
        # Verified against its exact UTF-8 bytes, not guessed from DB state.
        "911c9ba29b6934883b920841cbb719cde36ffeab97d834498a9ec85087db0374",
        hashlib.sha256(previous.encode("utf-8")).hexdigest(),
        hashlib.sha256(historic.encode("utf-8")).hexdigest(),
    }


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
                                if applied[file.name] not in known_legacy_checksums(file.name, raw):
                                    if file.name == "056-codigos-consulta-financiera-menores.sql":
                                        print(
                                            "Diagnóstico migración 056: checksum registrado="
                                            f"{applied[file.name]}, checksum del archivo={digest}; "
                                            "no se alteró el historial de PostgreSQL.",
                                            file=sys.stderr,
                                            flush=True,
                                        )
                                    raise RuntimeError(f"Migración aplicada cambió: {file.name}")
                                print(
                                    f"Migración histórica compatible: {file.name} "
                                    "(se conserva el checksum original; sin volver a aplicar DDL)",
                                    flush=True,
                                )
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
