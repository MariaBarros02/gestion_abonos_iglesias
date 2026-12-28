"""Verificación estática, sin red, sin credenciales y sin afectar PostgreSQL.

Ejecutar: python -m unittest discover -s tests -p 'render_deploy_contract.py'
"""
import ast
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


class RenderDeploymentContract(unittest.TestCase):
    def test_python_syntax(self):
        paths = (
            "backend/app/main.py",
            "backend/app/render_static.py",
            "scripts/render_migrate.py",
            "scripts/render_bootstrap.py",
        )
        for path in paths:
            with self.subTest(path=path):
                ast.parse((ROOT / path).read_text(encoding="utf-8"), filename=path)

    def test_free_blueprint_single_origin(self):
        yaml = (ROOT / "render.yaml").read_text(encoding="utf-8")
        self.assertRegex(yaml, r"(?m)^services:\s*$")
        self.assertRegex(yaml, r"(?m)^databases:\s*$")
        self.assertEqual(len(re.findall(r"(?m)^\s+- type: web\s*$", yaml)), 1)
        self.assertEqual(len(re.findall(r"(?m)^\s+- name: gestion-abonos-db\s*$", yaml)), 1)
        self.assertEqual(yaml.count("plan: free"), 2)
        self.assertIn("postgresMajorVersion: \"17\"", yaml)
        self.assertIn("dockerfilePath: ./Dockerfile.render", yaml)
        self.assertIn("property: connectionString", yaml)
        self.assertIn("healthCheckPath: /api/ready", yaml)
        self.assertNotIn("sync: false", yaml)
        self.assertNotIn("type: worker", yaml)
        self.assertNotIn("type: cron", yaml)

    def test_build_sources_exist_and_no_paid_resources(self):
        dockerfile = (ROOT / "Dockerfile.render").read_text(encoding="utf-8")
        for source in (
            "frontend/package.json", "frontend/package-lock.json",
            "backend/requirements.txt", "backend/app",
            "database/20-schema-v1.sql", "database/30-public-portal.sql",
            "scripts/render_migrate.py",
        ):
            with self.subTest(source=source):
                self.assertTrue((ROOT / source).exists(), source)
        self.assertIn("exec uvicorn", dockerfile)
        self.assertIn("PORT:-10000", dockerfile)
        self.assertNotIn("docker compose", dockerfile.lower())

    def test_migrations_and_bootstrap_are_non_destructive(self):
        scripts = list((ROOT / "database/migrations").glob("[0-9][0-9][0-9]-*.sql"))
        self.assertGreaterEqual(len(scripts), 55)
        for path in (
            ROOT / "database/20-schema-v1.sql",
            ROOT / "database/30-public-portal.sql",
            *scripts,
        ):
            with self.subTest(path=path.name):
                content = path.read_text(encoding="utf-8").strip()
                self.assertRegex(content, r"(?m)^BEGIN;\s*$")
                self.assertTrue(content.endswith("COMMIT;"))
        runner = (ROOT / "scripts/render_migrate.py").read_text(encoding="utf-8")
        self.assertIn("abonos_migracion_render", runner)
        self.assertIn("pg_advisory_lock", runner)
        self.assertIn("hashlib.sha256", runner)
        self.assertNotIn("TRUNCATE", runner)
        self.assertNotIn("limpiar_bd.sql", runner)

    def test_migrator_updates_applied_history_within_same_run(self):
        # Regression: the first deploy previously exited after 20-schema-v1.sql
        # because the in-memory applied map was not updated until restart.
        runner = (ROOT / "scripts/render_migrate.py").read_text(encoding="utf-8")
        self.assertIn("if file.name == BASE[1].name and BASE[0].name not in applied:", runner)
        self.assertIn("applied[file.name] = digest", runner)
        self.assertLess(
            runner.index("applied[file.name] = digest"),
            runner.index('print(f"Migración aplicada: {file.name}"'),
        )

    def test_same_origin_and_sensitive_cache(self):
        backend = (ROOT / "backend/app/main.py").read_text(encoding="utf-8")
        self.assertIn('os.getenv("DATABASE_URL"', backend)
        self.assertIn('os.getenv("RENDER_SERVE_FRONTEND")', backend)
        self.assertIn('Cache-Control', backend)
        static = (ROOT / "backend/app/render_static.py").read_text(encoding="utf-8")
        self.assertIn('startswith("/api/")', static)
        sw = (ROOT / "frontend/public/sw.js").read_text(encoding="utf-8")
        self.assertIn("url.pathname.startsWith('/api/')", sw)
        self.assertNotIn("cache.put(event.request", sw)


if __name__ == "__main__":
    unittest.main()
