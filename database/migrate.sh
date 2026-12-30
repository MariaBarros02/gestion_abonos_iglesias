#!/bin/sh
set -eu

set -- /opt/abonos/migrations/*.sql
if [ ! -r "$1" ]; then
    echo 'No se encontraron migraciones SQL legibles en /opt/abonos/migrations.' >&2
    exit 1
fi

# La migración 059 amplía las reglas de 057 (límites configurables y sin
# máximo obligatorio de 200). Compose reejecuta scripts en cada arranque:
# no reinstalar 057 cuando ya existe la función nueva de 059, porque
# rechazaría códigos legítimos con límites mayores. En bases nuevas se
# ejecutan 057, 058 y 059 en orden.
minor_codes_upgraded=$(psql --no-psqlrc --no-password --set ON_ERROR_STOP=1 \
    --host=/var/run/postgresql --username=postgres --dbname=abonos \
    --tuples-only --no-align --command="SELECT to_regprocedure('acceso.crear_codigo_consulta_menor_general(text,text,text,timestamptz,timestamptz,integer)') IS NOT NULL;")

for migration in "$@"; do
    if [ "${migration##*/}" = "057-codigo-consulta-menores-general.sql" ] \
        && [ "$minor_codes_upgraded" = "t" ]; then
        printf 'Omitiendo 057: ya se aplicó ampliación 059 de códigos de menores.\n'
        continue
    fi
    printf 'Aplicando %s\n' "${migration##*/}"
    psql --no-psqlrc --no-password --set ON_ERROR_STOP=1 \
        --host=/var/run/postgresql --username=postgres --dbname=abonos --file="$migration"
done
