"""Regresión: lotes antiguos guardaban contactos opcionales como cadenas vacías.

Ejecutar con PYTHONPATH=backend python tests/integrantes-importados-schema.py
No utiliza ni modifica PostgreSQL.
"""
from datetime import date, datetime, timezone

from pydantic import ValidationError

from app.members import Member, NewMember

sample = {
    "id": 41, "tipo_documento_id": 1, "tipo_documento": "Cédula",
    "documento": "00000123", "nombres": "María", "apellidos": "Importada",
    "nacimiento": date(1990, 1, 1), "genero": "NR",
    "edad": 36, "estado": "activo",
    "telefono": "", "correo": "", "ingreso": None,
    "ministerio_ids": [2, 3], "ministerios": ["Música", "Enseñanza"],
    "registrado": datetime(2026, 12, 24, tzinfo=timezone.utc),
}

member = Member.model_validate(sample)
assert member.telefono is None
assert member.correo is None
assert member.ingreso is None
assert member.documento == "00000123"
assert member.ministerio_ids == [2, 3]
assert Member.model_validate({**sample, "telefono": None, "correo": None}).documento == "00000123"
assert Member.model_validate({**sample, "correo": "maría@example.test"}).correo == "maría@example.test"

# La compatibilidad de campos opcionales NO debe anular validaciones genuinas.
for invalid in ({"telefono": " " * 3, "correo": "incorrecto"}, {"telefono": "123", "correo": "incorrecto"}):
    if invalid["correo"] == "incorrecto":
        try:
            Member.model_validate({**sample, **invalid})
            raise AssertionError("Se aceptó un correo no válido")
        except ValidationError:
            pass

new_member = {
    key: sample[key] for key in (
        "tipo_documento_id", "documento", "nombres", "apellidos", "nacimiento",
        "genero", "telefono", "correo", "ingreso", "ministerio_ids",
    )
}
assert NewMember.model_validate({**new_member, "politica_id": 1, "medio": "presencial"}).telefono is None
print("Compatibilidad de integrantes importados: OK.")
