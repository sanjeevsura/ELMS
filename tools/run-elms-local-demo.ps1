<#
.SYNOPSIS
Start an isolated ELMS indoor demonstration backend on the laptop's private LAN.
This script never changes the Windows firewall, exposes MongoDB, deploys a
public server, installs software system-wide, or uses existing database records.
Use the latest reviewed feature checkout and two test APKs on the same Wi-Fi.
#>
param([string]$BindAddress = "", [int]$Port = 8000)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$backend = Join-Path $root 'backend'
if (-not (Test-Path (Join-Path $backend 'requirements.txt'))) { throw 'Run this from the extracted ELMS repository tools folder.' }
function Is-PrivateIPv4([string]$ip) {
    return ($ip -match '^10\.' -or $ip -match '^192\.168\.' -or $ip -match '^172\.(1[6-9]|2[0-9]|3[01])\.')
}
if (-not $BindAddress) {
    $choices = @(Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.IPv4Address } | ForEach-Object { $_.IPv4Address.IPAddress } | Where-Object { Is-PrivateIPv4 $_ } | Select-Object -Unique)
    if ($choices.Count -ne 1) { throw 'Choose your private Wi-Fi IPv4 address: rerun with -BindAddress 192.168.x.x. Do not use a public or virtual-network address.' }
    $BindAddress = $choices[0]
}
if (-not (Is-PrivateIPv4 $BindAddress)) { throw 'Only a private IPv4 LAN address is allowed.' }
if (-not (Get-NetIPAddress -AddressFamily IPv4 -IPAddress $BindAddress -ErrorAction SilentlyContinue)) { throw 'The address is not assigned to this laptop.' }
Write-Host 'ELMS private indoor demo only. No live road/ambulance operation. Both devices must be on your trusted private Wi-Fi.' -ForegroundColor Yellow
if ((Read-Host 'Type INDOOR to continue') -cne 'INDOOR') { return }
if (-not (Test-NetConnection 127.0.0.1 -Port 27017 -InformationLevel Quiet)) { throw 'Start your local MongoDB service on localhost:27017, then rerun.' }
$venv = Join-Path $backend '.venv-elms-demo'
$python = Join-Path $venv 'Scripts\python.exe'
if (-not (Test-Path $python)) {
    if (Get-Command py -ErrorAction SilentlyContinue) { & py -3 -m venv $venv }
    elseif (Get-Command python -ErrorAction SilentlyContinue) { & python -m venv $venv }
    else { throw 'Python 3 is required.' }
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the local virtual environment.' }
}
& $python -m pip install -r (Join-Path $backend 'requirements.txt')
if ($LASTEXITCODE -ne 0) { throw 'Dependency installation failed.' }
$env:APP_ENV = 'development'
$env:AUTH_REQUIRED = 'false'
$env:AUTH_CREDENTIAL_HASHES = '{}'
$env:AUTH_EMERGENCY_TYPES = '{}'
$env:ENABLE_FCM = 'false'
$env:MONGODB_URI = 'mongodb://127.0.0.1:27017/?directConnection=true'
$env:DATABASE_NAME = 'elms_indoor_demo_' + (Get-Date -Format 'yyyyMMdd_HHmmss')
# No secrets, real location data, or existing database names are consumed.
Write-Host "On both APKs open Settings > Demo and enter $($BindAddress):$Port. Tap the connection test. Keep this window open." -ForegroundColor Cyan
Write-Host 'If Windows asks about network access, permit it only on your trusted private network. Never enable public network access. Ctrl+C stops the backend.'
Push-Location $backend
try { & $python -m uvicorn app.main:app --host $BindAddress --port $Port --workers 1 } finally { Pop-Location }
