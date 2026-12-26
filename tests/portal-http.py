"""Comprobaciones de integración contra un proyecto Compose de pruebas."""

import json
import sys
from urllib.error import HTTPError
from urllib.request import Request, urlopen


base_url, stage = sys.argv[1:]


def request(path, expected=200, method="GET"):
    try:
        response = urlopen(Request(base_url + path, method=method), timeout=10)
    except HTTPError as error:
        response = error

    with response:
        body = response.read().decode()
        assert response.status == expected, (path, response.status, body)
        if path.startswith("/api/"):
            assert response.headers["Cache-Control"] == "no-store", path
            return json.loads(body)
        return body, response.headers


public = "/api/v1/public"
if stage == "empty":
    assert request("/api/health") == {"status": "ok"}
    assert request("/api/ready") == {"status": "ready"}
    html, headers = request("/")
    assert 'lang="es"' in html and "/assets/" in html
    assert "frame-ancestors 'none'" in headers["Content-Security-Policy"]
    manifest, headers = request("/manifest.webmanifest")
    assert headers.get_content_type() == "application/manifest+json"
    assert json.loads(manifest)["start_url"] == "/?lang=es"
    manifest_en, headers_en = request("/manifest-en.webmanifest")
    assert headers_en.get_content_type() == "application/manifest+json"
    assert json.loads(manifest_en)["start_url"] == "/?lang=en"
    assert "You’re offline" in request("/offline-en.html")[0]
    assert "Sin conexión" in request("/offline.html")[0]
    assert request(f"{public}/iglesia") is None
    assert request(f"{public}/eventos") == {"items": [], "siguiente_offset": None}
    assert request(f"{public}/recaudos") == {"items": [], "siguiente_offset": None}
elif stage == "populated":
    church = request(f"{public}/iglesia")
    assert church["nombre"] == "Iglesia de pruebas"
    assert church["moneda"] == "COP" and church["zona_horaria"] == "America/Bogota"
    assert church["horarios"] == ["Domingo, 9:00 a. m."]
    assert church["correo"] == "portal@example.test"
    assert "NO-PUBLICAR" not in json.dumps(church)
    events = request(f"{public}/eventos?limite=50")
    by_name = {item["nombre"]: item for item in events["items"]}
    assert {"Jornada abierta", "Encuentro comunitario", "Campaña publicada"} <= by_name.keys(), events
    assert by_name["Jornada abierta"]["es_de_pago"] is True
    assert by_name["Jornada abierta"]["tipo"] == "evento"
    assert by_name["Jornada abierta"]["precio_publico"] == "12500.00"
    assert "meta" not in by_name["Jornada abierta"]
    assert by_name["Encuentro comunitario"]["precio_publico"] is None
    assert by_name["Campaña publicada"]["tipo"] == "recaudo"
    if "Recaudo unificado de prueba" in by_name:
        assert by_name["Recaudo unificado de prueba"]["tipo"] == "recaudo"
    first = request(f"{public}/eventos?limite=1")
    second = request(f"{public}/eventos?limite=1&offset=1")
    assert first["siguiente_offset"] == 1 and second["siguiente_offset"] == 2
    assert first["items"][0]["id"] != second["items"][0]["id"] or first["items"][0]["tipo"] != second["items"][0]["tipo"]
    campaigns = request(f"{public}/recaudos")
    assert "Campaña publicada" in [campaign["nombre"] for campaign in campaigns["items"]]
    assert all(set(campaign) == {"id", "nombre", "descripcion"} for campaign in campaigns["items"])
    assert "12345.67" not in json.dumps(campaigns)
    request(f"{public}/eventos?limite=0", 422)
    request(f"{public}/recaudos?offset=-1", 422)
    request(f"{public}/iglesia", 405, method="POST")
elif stage == "unavailable":
    assert request("/api/health") == {"status": "ok"}
    expected_error = {"detail": "Base de datos temporalmente no disponible."}
    assert request("/api/ready", 503) == expected_error
    assert request(f"{public}/iglesia", 503) == expected_error
else:
    raise ValueError(stage)

print(f"HTTP verificado ({stage}).")
