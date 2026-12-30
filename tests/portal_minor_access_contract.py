"""Contrato estructural de consultas financieras de menores.
Ejecución: python -m unittest discover -s tests -p 'portal_minor_access_contract.py'
No altera datos ni sustituye las pruebas PostgreSQL/HTTP reales.
"""
import ast
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class MinorFinancialAccessContract(unittest.TestCase):
    def test_backend_python_syntax(self):
        for filename in ("backend/app/codes.py", "backend/app/member_portal.py"):
            with self.subTest(filename=filename):
                ast.parse((ROOT / filename).read_text(encoding="utf-8"))

    def test_minor_access_only_with_one_time_child_code(self):
        sql = (ROOT / "database/migrations/056-codigos-consulta-financiera-menores.sql").read_text(encoding="utf-8")
        for expected in (
            "integrante_id bigint NOT NULL REFERENCES iglesia.integrante(id)",
            "hash_codigo text UNIQUE NOT NULL",
            "usos integer NOT NULL DEFAULT 0 CHECK(usos BETWEEN 0 AND 1)",
            "c.integrante_id=menor_id",
            "c.usos=0",
            "FOR UPDATE",
            "UPDATE iglesia.codigo_consulta_menor SET usos=1",
            "acceso.menor_elegible_consulta",
            "v.resultado='aprobado'",
            "comprobada_representacion",
            "comprobada_autorizacion",
            "cm.revocado IS NULL",
            "cm.fin>instante",
            "s.hash_token=p_hash",
            "REVOKE ALL ON TABLE iglesia.codigo_consulta_menor",
        ):
            with self.subTest(expected=expected):
                self.assertIn(expected, sql)
        self.assertTrue(sql.startswith("BEGIN;"))
        self.assertTrue(sql.strip().endswith("COMMIT;"))
        expiry = (ROOT / "database/migrations/058-caducidad-codigo-menores-configurable.sql").read_text(encoding="utf-8")
        self.assertIn("p_fin<=clock_timestamp()", expiry)
        self.assertIn("p_inicio>=p_fin", expiry)
        self.assertNotIn("interval '24 hours'", expiry)
        self.assertIn("acceso.crear_codigo_consulta_menor_general", expiry)

    def test_shared_code_has_limits_and_minor_scope(self):
        sql = (ROOT / "database/migrations/057-codigo-consulta-menores-general.sql").read_text(encoding="utf-8")
        checks = (
            "CREATE OR REPLACE FUNCTION acceso.crear_codigo_consulta_menor_general",
            "ARRAY['pastoral']",
            "p_fin<=clock_timestamp()", 
            "p_limite NOT BETWEEN 1 AND 200",
            "c.usos<c.limite",
            "FOR UPDATE",
            "UPDATE iglesia.codigo_consulta_menor SET usos=usos+1",
            "acceso.menor_elegible_consulta(menor_id,p_edad)",
            "INSERT INTO iglesia.sesion(integrante_id,hash_token",
            "cm.revocado IS NULL AND cm.fin>instante",
            "acceso.menor_elegible_consulta(i.id,18)",
            "integrante_id DROP NOT NULL",
        )
        for check in checks:
            with self.subTest(check=check):
                self.assertIn(check, sql)
        self.assertEqual(sql.count("$"), 8)
        self.assertTrue(sql.startswith("BEGIN;"))
        self.assertTrue(sql.strip().endswith("COMMIT;"))

    def test_events_loading_isolated_from_minor_codes(self):
        frontend = (ROOT / "frontend/src/CodesPanel.vue").read_text(encoding="utf-8")
        self.assertIn("Promise.allSettled", frontend)
        self.assertIn("events.value = results[0].value", frontend)
        self.assertNotIn("request(endpoint + '/menores/tipos-documento')", frontend)
        self.assertIn("limite: limite || null", frontend)
        self.assertIn("codigo: codigo || randomCode(Number(longitud))", frontend)
        self.assertIn('<select v-model="destination"', frontend)
        self.assertIn('<option value="menor">Consulta de abonos de menores</option>', frontend)
        self.assertIn("v-for=\"event in events\"", frontend)
        self.assertNotIn('<select v-model="draft.evento_id"', frontend)
        sql = (ROOT / "database/migrations/059-codigos-menores-logica-unificada.sql").read_text(encoding="utf-8")
        self.assertIn("limite DROP NOT NULL", sql)
        self.assertIn("p_codigo !~ '^[A-Z0-9]{6,32}
        self.assertIn("v-if=\"loadIssues.length\"", frontend)
        server = (ROOT / "backend/app/codes.py").read_text(encoding="utf-8")
        self.assertIn("acceso.crear_codigo_consulta_menor_general", server)
        self.assertIn("integrante_id: int | None", server)

    def test_general_minor_session_remains_enabled_after_migrations(self):
        # Docker Compose reapplies 056 (individual-only) at each startup and
        # skips 057 after 059 exists. The last migration must restore the
        # generalized, per-member authorization before the backend starts.
        root = ROOT / "database/migrations"
        latest = (root / "060-sesiones-consulta-menores-general.sql").read_text(encoding="utf-8")
        self.assertIn("CREATE OR REPLACE FUNCTION acceso.integrante_de_consulta(", latest)
        self.assertIn("cm.alcance='general' AND cm.integrante_id IS NULL", latest)
        self.assertIn("cm.integrante_id=i.id AND cm.alcance='individual'", latest)
        self.assertIn("cm.revocado IS NULL AND cm.fin>instante", latest)
        self.assertIn("acceso.menor_elegible_consulta(i.id,18)", latest)
        self.assertIn("s.integrante_id INTO member_id", latest)
        self.assertIn("s.hash_token=p_hash", latest)
        self.assertIn("p_renovar", latest)
        self.assertTrue(latest.startswith("BEGIN;"))
        self.assertTrue(latest.strip().endswith("COMMIT;"))
        self.assertEqual(latest.count("$"), 2)
        migrator = (ROOT / "database/migrate.sh").read_text(encoding="utf-8")
        self.assertIn('057-codigo-consulta-menores-general.sql', migrator)
        self.assertFalse("060-sesiones-consulta-menores-general.sql" in migrator)

    def test_adult_access_and_public_approvals_unchanged(self):
        server = (ROOT / "backend/app/member_portal.py").read_text(encoding="utf-8")
        self.assertIn("acceso.abrir_consulta_integrante", server)
        self.assertIn("acceso.abrir_consulta_menor", server)
        self.assertIn("require_captcha", server)
        self.assertIn("require_same_origin", server)
        self.assertIn('secure=secure_cookie(request)', server)
        settings = (ROOT / "backend/app/settings.py").read_text(encoding="utf-8")
        self.assertIn('if flag("PUBLIC_MINOR_FINANCIAL_QUERY_ENABLED"):', settings)

    def test_code_can_only_be_generated_by_pastoral(self):
        server = (ROOT / "backend/app/codes.py").read_text(encoding="utf-8")
        self.assertIn('require_roles(request, "pastoral")', server)
        self.assertIn('secrets.choice(CODE_ALPHABET) for _ in range(24)', server)
        self.assertIn("acceso.crear_codigo_consulta_menor", server)
        self.assertIn("acceso.revocar_codigo_consulta_menor", server)
        self.assertNotIn("captcha_site_key = False", server)


if __name__ == "__main__":
    unittest.main()
", sql)
        self.assertIn("p_limite IS NOT NULL", sql)
        self.assertIn("(c.limite IS NULL OR c.usos<c.limite)", sql)
        self.assertIn("acceso.listar_codigos_consulta_menor_visibles", sql)
        self.assertTrue(sql.strip().endswith("COMMIT;"))
        server = (ROOT / "backend/app/codes.py").read_text(encoding="utf-8")
        self.assertIn("codigo: str | None", server)
        self.assertIn("limite: int | None", server)
        self.assertIn("acceso.crear_codigo_consulta_menor_general(%s,%s,%s,%s,%s,%s)", server)
        portal = (ROOT / "backend/app/member_portal.py").read_text(encoding="utf-8")
        self.assertIn('pattern=r"^[A-Z0-9]{6,32}$"', portal)
        self.assertIn("v-if=\"loadIssues.length\"", frontend)
        server = (ROOT / "backend/app/codes.py").read_text(encoding="utf-8")
        self.assertIn("acceso.crear_codigo_consulta_menor_general", server)
        self.assertIn("integrante_id: int | None", server)

    def test_adult_access_and_public_approvals_unchanged(self):
        server = (ROOT / "backend/app/member_portal.py").read_text(encoding="utf-8")
        self.assertIn("acceso.abrir_consulta_integrante", server)
        self.assertIn("acceso.abrir_consulta_menor", server)
        self.assertIn("require_captcha", server)
        self.assertIn("require_same_origin", server)
        self.assertIn('secure=secure_cookie(request)', server)
        settings = (ROOT / "backend/app/settings.py").read_text(encoding="utf-8")
        self.assertIn('if flag("PUBLIC_MINOR_FINANCIAL_QUERY_ENABLED"):', settings)

    def test_code_can_only_be_generated_by_pastoral(self):
        server = (ROOT / "backend/app/codes.py").read_text(encoding="utf-8")
        self.assertIn('require_roles(request, "pastoral")', server)
        self.assertIn('secrets.choice(CODE_ALPHABET) for _ in range(24)', server)
        self.assertIn("acceso.crear_codigo_consulta_menor", server)
        self.assertIn("acceso.revocar_codigo_consulta_menor", server)
        self.assertNotIn("captcha_site_key = False", server)


if __name__ == "__main__":
    unittest.main()
