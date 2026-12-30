"""Regresión: un código secreto de menor no debe producir HTTP 500 durante
la validación Pydantic. Ejecutar con:
python -m unittest discover -s tests -p 'member_portal_identity_validation.py'
"""
import ast
from pathlib import Path
import re
import unittest

from pydantic import BaseModel, Field, SecretStr, ValidationError, field_validator

ROOT = Path(__file__).resolve().parents[1]


def identity_model():
    source = (ROOT / "backend/app/member_portal.py").read_text(encoding="utf-8")
    tree = ast.parse(source)
    node = next(item for item in tree.body if isinstance(item, ast.ClassDef) and item.name == "Identity")
    module = ast.Module(body=[node], type_ignores=[])
    namespace = {
        "BaseModel": BaseModel, "Field": Field, "SecretStr": SecretStr,
        "field_validator": field_validator, "re": re,
    }
    exec(compile(ast.fix_missing_locations(module), "<Identity>", "exec"), namespace)
    return namespace["Identity"]


class IdentityValidationTest(unittest.TestCase):
    def test_valid_minor_codes_and_adult_consultation(self):
        Identity = identity_model()
        for code in (None, "ABC123", "A" * 32):
            with self.subTest(code=code):
                model = Identity(tipo_documento_id=1, documento="00123",
                                 captcha="CAPTCHA-VALIDO", codigo_menor=code)
                self.assertEqual(model.codigo_menor.get_secret_value() if code else None, code)

    def test_bad_codes_are_validation_errors_not_type_errors(self):
        Identity = identity_model()
        for code in ("", "A" * 5, "A" * 33, "ABC-123", "abc123", "áááááá"):
            with self.subTest(code=code):
                with self.assertRaises(ValidationError):
                    Identity(tipo_documento_id=1, documento="00123",
                             captcha="CAPTCHA-VALIDO", codigo_menor=code)

    def test_redacted_secret_representation(self):
        model = identity_model()(tipo_documento_id=1, documento="00123",
                                 captcha="CAPTCHA-VALIDO", codigo_menor="ABC123")
        self.assertNotIn("ABC123", repr(model))


if __name__ == "__main__":
    unittest.main()
