"""Compatibilidad estricta de versiones históricas de la migración 056.

Ejecutar: python -m unittest discover -s tests -p 'render_migration_legacy_test.py'
La prueba no necesita conexión PostgreSQL ni altera datos.
"""
import ast
import hashlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
NAME = "056-codigos-consulta-financiera-menores.sql"


def compatibility_checker():
    source = (ROOT / "scripts/render_migrate.py").read_text(encoding="utf-8")
    tree = ast.parse(source)
    node = next(
        item for item in tree.body
        if isinstance(item, ast.FunctionDef) and item.name == "known_legacy_checksums"
    )
    module = ast.fix_missing_locations(ast.Module(body=[node], type_ignores=[]))
    namespace = {"hashlib": hashlib}
    exec(compile(module, "<render_migrate>", "exec"), namespace)
    return namespace["known_legacy_checksums"]


class LegacyMigrationChecksumsTest(unittest.TestCase):
    def setUp(self):
        self.check = compatibility_checker()
        self.original = (ROOT / "database/migrations" / NAME).read_text(encoding="utf-8")

    def test_only_known_historical_056_versions_are_accepted(self):
        accepted = self.check(NAME, self.original)
        self.assertEqual(len(accepted), 3)
        self.assertIn(
            "911c9ba29b6934883b920841cbb719cde36ffeab97d834498a9ec85087db0374",
            accepted,
        )
        self.assertTrue(all(len(sha) == 64 for sha in accepted))
        current = hashlib.sha256(self.original.encode("utf-8")).hexdigest()
        self.assertNotIn(current, accepted)

    def test_other_migrations_have_no_checksum_exception(self):
        self.assertEqual(
            self.check("055-historial-unificado-integrantes.sql", self.original), set()
        )
        self.assertEqual(
            self.check("057-codigo-consulta-menores-general.sql", self.original), set()
        )

    def test_unknown_or_modified_056_is_rejected(self):
        tampered = self.original.replace(
            "SELECT pg_advisory_xact_lock(87102);",
            "SELECT pg_advisory_xact_lock(87103);",
        )
        self.assertNotEqual(tampered, self.original)
        self.assertEqual(self.check(NAME, tampered), set())

    def test_migration_061_restores_latest_verified_minor_approval(self):
        migration = (
            ROOT / "database/migrations/061-validacion-menores-ultima-aprobacion.sql"
        ).read_text(encoding="utf-8")
        for condition in (
            "acceso.menor_elegible_consulta",
            "v.id=(SELECT v2.id",
            "v.resultado='aprobado'",
            "comprobada_representacion",
            "comprobada_autorizacion",
        ):
            self.assertIn(condition, migration)
        self.assertTrue(migration.startswith("BEGIN;"))
        self.assertTrue(migration.strip().endswith("COMMIT;"))


if __name__ == "__main__":
    unittest.main()
