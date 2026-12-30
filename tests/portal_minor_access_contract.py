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
