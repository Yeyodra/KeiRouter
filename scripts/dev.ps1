#Requires -Version 5.1
<#
.SYNOPSIS
    Run KeiRouter backend + dashboard on Windows (make dev equivalent).

.DESCRIPTION
    Starts Go backend (:20180), waits for /healthz, then Vite dashboard (:5180).
    Ctrl-C stops both.

.PARAMETER SkipInstall
    Skip npm install / go mod download even if node_modules is missing.

.EXAMPLE
    .\scripts\dev.ps1
#>
[CmdletBinding()]
param(
    [switch]$SkipInstall
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$BackendDir = Join-Path $Root "backend"
$FrontendDir = Join-Path $Root "frontend"
$HealthUrl = "http://127.0.0.1:20180/healthz"
$backend = $null
$frontend = $null

function Write-Info($msg) { Write-Host "> $msg" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-Host "OK $msg" -ForegroundColor Green }
function Die($msg)        { Write-Host "ERROR $msg" -ForegroundColor Red; exit 1 }

function Stop-Dev {
    foreach ($p in @($frontend, $backend)) {
        if ($null -eq $p) { continue }
        try {
            if (-not $p.HasExited) {
                Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
                Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
                    Where-Object { $_.ParentProcessId -eq $p.Id } |
                    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
            }
        } catch {}
    }
}

trap {
    Stop-Dev
    break
}

if (-not (Get-Command go -ErrorAction SilentlyContinue)) { Die "Go not found. Install Go 1.24+." }
if (-not (Get-Command npm -ErrorAction SilentlyContinue)) { Die "npm not found. Install Node.js 20+." }
if (-not (Test-Path (Join-Path $BackendDir "go.mod"))) { Die "backend/ not found under $Root" }
if (-not (Test-Path (Join-Path $FrontendDir "package.json"))) { Die "frontend/ not found under $Root" }

if (-not $SkipInstall) {
    $nm = Join-Path $FrontendDir "node_modules"
    if (-not (Test-Path $nm)) {
        Write-Info "Installing frontend deps..."
        Push-Location $FrontendDir
        try { npm install } finally { Pop-Location }
    }
    Write-Info "Downloading Go modules..."
    Push-Location $BackendDir
    try { go mod download } finally { Pop-Location }
}

Write-Host ""
Write-Host "  KeiRouter dev" -ForegroundColor Green
Write-Host "  Backend   http://localhost:20180" -ForegroundColor DarkGray
Write-Host "  Dashboard http://localhost:5180  (password: keirouter)" -ForegroundColor DarkGray
Write-Host ""

Write-Info "Starting backend..."
$backend = Start-Process -FilePath "go" -ArgumentList @("run", "./cmd/keirouter") `
    -WorkingDirectory $BackendDir -PassThru -NoNewWindow

$ready = $false
for ($i = 0; $i -lt 60; $i++) {
    if ($backend.HasExited) { Die "Backend exited early (code $($backend.ExitCode))." }
    try {
        $r = Invoke-WebRequest -Uri $HealthUrl -UseBasicParsing -TimeoutSec 2
        if ($r.StatusCode -eq 200) { $ready = $true; break }
    } catch {}
    Start-Sleep -Milliseconds 500
}
if (-not $ready) {
    Stop-Dev
    Die "Backend did not become healthy on $HealthUrl"
}
Write-Ok "Backend ready"

Write-Info "Starting frontend..."
$frontend = Start-Process -FilePath "npm" -ArgumentList @("run", "dev") `
    -WorkingDirectory $FrontendDir -PassThru -NoNewWindow

Write-Ok "Both running. Ctrl-C to stop."
try {
    while ($true) {
        if ($backend.HasExited) { Die "Backend stopped (code $($backend.ExitCode))." }
        if ($frontend.HasExited) { Die "Frontend stopped (code $($frontend.ExitCode))." }
        Start-Sleep -Seconds 1
    }
} finally {
    Stop-Dev
}
