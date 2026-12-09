#requires -Version 5.1
<#
.SYNOPSIS
  Inicializa y arranca la aplicación en Windows con Docker Desktop.
.EXAMPLE
  .\scripts\start-windows.ps1
.EXAMPLE
  .\scripts\start-windows.ps1 -Correo Brevo
#>
param(
    [ValidateSet('Mailpit', 'Brevo', 'Deshabilitado')]
    [string]$Correo = 'Mailpit',
    [switch]$ValidateOnly,
    [switch]$Detener
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$envPath = Join-Path $root '.env'

if (-not (Test-Path -LiteralPath $envPath)) {
    & (Join-Path $PSScriptRoot 'init-dev-env.ps1')
}

# Read only literal KEY=VALUE pairs. Never execute the local configuration file.
$config = @{}
foreach ($line in [System.IO.File]::ReadAllLines($envPath)) {
    if ($line -match '^\s*(?:#|$)') { continue }
    if ($line -match '^([A-Za-z_][A-Za-z0-9_]*)=(.*)$') {
        if ($config.ContainsKey($Matches[1])) { throw "La variable $($Matches[1]) aparece dos veces en .env." }
        $config[$Matches[1]] = $Matches[2].Trim()
    }
}

foreach ($name in @('POSTGRES_ADMIN_PASSWORD', 'POSTGRES_APP_PASSWORD')) {
    if (-not $config.ContainsKey($name) -or $config[$name] -notmatch '^[0-9a-fA-F]{64}$') {
        throw "Falta $name o no contiene los 64 caracteres hexadecimales generados por init-dev-env.ps1."
    }
}

if ($Correo -eq 'Brevo') {
    if (-not $config.ContainsKey('BREVO_API_KEY') -or [string]::IsNullOrWhiteSpace($config['BREVO_API_KEY'])) {
        throw 'Configura BREVO_API_KEY en .env antes de seleccionar Brevo.'
    }
    if (-not $config.ContainsKey('EMAIL_FROM') -or $config['EMAIL_FROM'] -notmatch '^[^@\s]+@[^@\s]+$' -or
        $config['EMAIL_FROM'] -like '*example*') {
        throw 'Configura EMAIL_FROM con un remitente verificado en Brevo.'
    }
    if ($config['APP_ENV'] -ne 'production' -and
        (-not $config.ContainsKey('EMAIL_TEST_RECIPIENT') -or $config['EMAIL_TEST_RECIPIENT'] -notmatch '^[^@\s]+@[^@\s]+$')) {
        throw 'Brevo en desarrollo o QA requiere EMAIL_TEST_RECIPIENT en .env.'
    }
}

if ($ValidateOnly) {
    Write-Output 'Configuración local validada. No se inició Docker ni se envió correo.'
    return
}

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    throw 'Instala Docker Desktop y habilita su integración con PowerShell.'
}
& docker compose version *> $null
if ($LASTEXITCODE -ne 0) { throw 'Se requiere Docker Compose v2.' }
& docker info --format '{{.OSType}}' *> $null
if ($LASTEXITCODE -ne 0) { throw 'Inicia Docker Desktop antes de continuar.' }
$dockerOS = (& docker info --format '{{.OSType}}').Trim()
if ($dockerOS -ne 'linux') { throw 'Configura Docker Desktop en modo contenedores Linux.' }

$previousAdmin = [Environment]::GetEnvironmentVariable('POSTGRES_ADMIN_PASSWORD', 'Process')
$previousApp = [Environment]::GetEnvironmentVariable('POSTGRES_APP_PASSWORD', 'Process')
$previousProvider = [Environment]::GetEnvironmentVariable('EMAIL_PROVIDER', 'Process')
try {
    [Environment]::SetEnvironmentVariable('POSTGRES_ADMIN_PASSWORD', $config['POSTGRES_ADMIN_PASSWORD'], 'Process')
    [Environment]::SetEnvironmentVariable('POSTGRES_APP_PASSWORD', $config['POSTGRES_APP_PASSWORD'], 'Process')
    $provider = switch ($Correo) { 'Brevo' { 'brevo' } 'Mailpit' { 'mailpit' } default { 'disabled' } }
    [Environment]::SetEnvironmentVariable('EMAIL_PROVIDER', $provider, 'Process')
    $arguments = @('compose', '--env-file', $envPath, '-f', (Join-Path $root 'compose.yaml'))
    if ($Correo -eq 'Mailpit') { $arguments += @('-f', (Join-Path $root 'compose.mailpit.yaml')) }

    & docker @arguments config --quiet
    if ($LASTEXITCODE -ne 0) { throw 'Docker Compose rechazó la configuración. Revisa .env y los archivos Compose.' }
    if ($Detener) {
        & docker @arguments down
        if ($LASTEXITCODE -ne 0) { throw 'Docker Compose no pudo detener el proyecto.' }
        Write-Output 'Contenedores detenidos; el volumen de PostgreSQL se conserva.'
        return
    }
    # Environment-backed Compose secrets are snapshotted when a container is
    # created. Refresh db before syncing its login role with the current .env.
    & docker @arguments up -d --build --force-recreate --wait db
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo iniciar PostgreSQL. Consulta docker compose logs db.' }
    & docker @arguments exec -T -u postgres db abonos-sync-app-password
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo sincronizar la contraseña de abonos_app.' }
    & docker @arguments up -d --build --force-recreate --no-deps backend
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo recrear el backend con el secreto actual.' }
    & docker @arguments up -d --build --wait
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo iniciar la aplicación. Consulta docker compose logs db migrate backend frontend.' }

    $port = if ($config['ABONOS_PORT']) { $config['ABONOS_PORT'] } else { '3000' }
    if ($port -notmatch '^\d{1,5}$' -or [int]$port -gt 65535 -or [int]$port -lt 1) {
        throw 'ABONOS_PORT debe ser un puerto válido.'
    }
    $ready = Invoke-RestMethod -Uri "http://127.0.0.1:$port/api/ready" -TimeoutSec 10
    Write-Output "Aplicación lista: http://localhost:$port/"
    Write-Output "Swagger UI: http://localhost:$port/api/docs"
    if ($Correo -eq 'Mailpit') {
        $mailPort = if ($config['MAILPIT_PORT']) { $config['MAILPIT_PORT'] } else { '8025' }
        Write-Output "Buzón local: http://localhost:$mailPort/"
    }
}
finally {
    [Environment]::SetEnvironmentVariable('POSTGRES_ADMIN_PASSWORD', $previousAdmin, 'Process')
    [Environment]::SetEnvironmentVariable('POSTGRES_APP_PASSWORD', $previousApp, 'Process')
    [Environment]::SetEnvironmentVariable('EMAIL_PROVIDER', $previousProvider, 'Process')
}
