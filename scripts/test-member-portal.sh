#!/usr/bin/env bash
# Sólo para CI/desarrollo: no habilita ni modifica un despliegue de producción.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
project="abonos-member-qa-$(openssl rand -hex 6)"
export POSTGRES_ADMIN_PASSWORD="$(openssl rand -hex 32)"
export POSTGRES_APP_PASSWORD="$(openssl rand -hex 32)"
export APP_ENV=development APP_BASE_URL=http://localhost:3000
export CAPTCHA_PROVIDER=cloudflare_turnstile CAPTCHA_ENABLED=true
# Claves de prueba públicas de Cloudflare, nunca claves reales.
export CAPTCHA_SITE_KEY=1x00000000000000000000AA
export CAPTCHA_SECRET_KEY=1x0000000000000000000000000000000AA
export CAPTCHA_ALLOWED_HOSTS=localhost,127.0.0.1
export PUBLIC_QUERY_ENABLED=true PUBLIC_QUERY_PRIVACY_APPROVED=true
export PUBLIC_MINOR_FINANCIAL_QUERY_ENABLED=false
export ABONOS_BIND_ADDRESS=127.0.0.1 ABONOS_PORT=0 EMAIL_PROVIDER=disabled
compose() { docker compose -p "$project" "$@"; }
cleanup() {
  local rc=$?
  if (( rc != 0 )); then compose logs --tail 80 >&2 || true; fi
  compose down --volumes --remove-orphans
  return "$rc"
}
trap cleanup EXIT
compose up -d --build --wait
compose exec -T -u postgres db psql -X -v ON_ERROR_STOP=1 -U postgres -d abonos < tests/portal-integrante-fixtures.sql
base_url="http://$(compose port frontend 8080)"
python3 tests/portal-integrante-activo-http.py "$base_url"
compose exec -T backend python - < tests/load/portal-integrante.py
