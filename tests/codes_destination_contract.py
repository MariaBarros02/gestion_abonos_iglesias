"""Regresión del selector «Destino del código».

Verificar con: python -m unittest discover -s tests -p 'codes_destination_contract.py'
"""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "frontend/src/CodesPanel.vue").read_text(encoding="utf-8")


class CodesDestinationContract(unittest.TestCase):
    def test_same_dropdown_contains_autoregistration_events_and_minor_authorization(self):
        self.assertIn('<select v-model="destination" class="language-select" @change="changeDestination">', SOURCE)
        self.assertIn('<option value="registro">', SOURCE)
        self.assertIn('<option value="menor">Autorización para consultar abonos de menores de edad</option>', SOURCE)
        self.assertIn('<option v-for="event in events"', SOURCE)
        self.assertNotIn('<select v-model="purpose"', SOURCE)
        self.assertNotIn('<label v-if="purpose===\'evento\'">Evento', SOURCE)

    def test_minor_destination_wires_authorization_fields(self):
        self.assertIn("purpose.value = 'menor'", SOURCE)
        self.assertIn("v-if=\"purpose==='menor'\"", SOURCE)
        self.assertIn("endpoint + '/menores', 'POST'", SOURCE)
        self.assertIn("tipo_documento_id: Number(minorDraft.tipo_documento_id)", SOURCE)
        self.assertIn("documento: minorDraft.documento.trim()", SOURCE)

    def test_event_selection_and_reset_kept(self):
        self.assertIn("draft.evento_id = Number(destination.value.slice(7))", SOURCE)
        self.assertIn("purpose.value = 'registro'", SOURCE)
        self.assertIn("destination.value = 'registro'", SOURCE)
        self.assertIn("evento_id: evento_id || null", SOURCE)

    def test_code_types_use_separate_revocation_routes(self):
        self.assertIn("revokeMinor.value", SOURCE)
        self.assertIn('revoke === item.id && revokeMinor', SOURCE)
        self.assertIn('revoke === item.id && !revokeMinor', SOURCE)


if __name__ == "__main__":
    unittest.main()
