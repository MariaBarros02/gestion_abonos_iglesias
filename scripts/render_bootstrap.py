#!/usr/bin/env python3
"""Inicialización INTERACTIVA de instancia y cuentas QA de una base Render vacía.

No ejecutarlo en producción ni automatizarlo como parte del arranque.
Nunca imprime ni persiste credenciales en archivos.
"""
from datetime import date
from getpass import getpass
import os
from pathlib import Path
import sys

import psycopg

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "backend"))
from app.passwords import hash_password  # noqa: E402


def asked(label):
    value = input(label).strip()
    if not value:
        raise ValueError("El campo es obligatorio.")
    return value


def first_account(role, type_id):
    print(f"Cuenta {role} (datos reales introducidos localmente, no en GitHub)")
    first = asked("Nombres: ")
    last = asked("Apellidos: ")
    document = asked("Documento (se conserva como texto): ")
    birth = date.fromisoformat(asked("Nacimiento (AAAA-MM-DD): "))
    email = asked("Correo de acceso: ").lower()
    if "@" not in email or len(email) > 254:
        raise ValueError("Correo inválido.")
    password = getpass("Contraseña (mínimo 12 caracteres): ")
    confirmation = getpass("Confirmar contraseña: ")
    if len(password) < 12 or password != confirmation:
        raise ValueError("Contraseña débil o confirmación distinta.")
    return (type_id, document, first, last, birth, email, hash_password(password), role)


def main():
    database_url = os.getenv("DATABASE_URL", "")
    if not database_url.startswith(("postgresql://", "postgres://")):
        raise RuntimeError("Establece DATABASE_URL externamente con el enlace de acceso a PostgreSQL Render.")
    print("INICIALIZACIÓN QA — solo en una BD vacía y usando TLS / conexión autorizada.")
    church = asked("Nombre real de la iglesia: ")
    with psycopg.connect(database_url, connect_timeout=10) as conn:
        with conn.cursor() as cur:
            if cur.execute("SELECT count(*) FROM iglesia.usuario").fetchone()[0]:
                raise RuntimeError("La base ya contiene cuentas. No se modificarán usuarios existentes.")
            # La instancia pertenece al usuario que la configura, no contiene datos ficticios.
            cur.execute("""
                INSERT INTO iglesia.instancia(id,nombre,pais,moneda,zona_horaria,locale)
                VALUES (1,%s,'CO','COP','America/Bogota','es-CO')
                ON CONFLICT (id) DO NOTHING
            """, (church,))
            row = cur.execute(
                "SELECT id FROM iglesia.tipo_documento WHERE nombre = %s", ("Cédula de ciudadanía",)
            ).fetchone()
            if row:
                type_id = row[0]
            else:
                type_id = cur.execute(
                    "INSERT INTO iglesia.tipo_documento(nombre) VALUES (%s) RETURNING id",
                    ("Cédula de ciudadanía",),
                ).fetchone()[0]
            accounts = [first_account("tecnico", type_id), first_account("pastoral", type_id)]
            for type_id, document, first, last, birth, email, hashed, role in accounts:
                person_id = cur.execute("""
                    INSERT INTO iglesia.persona(tipo_documento_id,documento,nombres,apellidos,nacimiento,genero)
                    VALUES (%s,%s,%s,%s,%s,'NR') RETURNING id
                """, (type_id, document, first, last, birth)).fetchone()[0]
                cur.execute("""
                    INSERT INTO iglesia.usuario(persona_id,correo,hash_clave,rol,estado)
                    VALUES (%s,%s,%s,%s,'activo')
                """, (person_id, email, hashed, role))
    print("Instancia y dos cuentas creadas. Cambia o protege las credenciales; no las compartas.")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, psycopg.Error, RuntimeError) as error:
        print(f"Inicialización cancelada: {error}", file=sys.stderr)
        sys.exit(1)
