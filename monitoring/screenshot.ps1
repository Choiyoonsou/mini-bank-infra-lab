<#
.SYNOPSIS
  Saves a full-page PNG of the Grafana dashboard using headless Microsoft Edge (no extra installs).
  Kiosk mode hides the Grafana menus; the window height covers the whole dashboard.

.EXAMPLE
  .\monitoring\screenshot.ps1
  .\monitoring\screenshot.ps1 -From now-6h -Out D:\homelab\screens\incident.png
  .\monitoring\screenshot.ps1 -From 2026-12-03T08:30:00 -To 2026-12-03T09:40:00   # a fixed window
#>
param(
    [string]$From = 'now-3h',
    [string]$To = 'now',
    [string]$Out = ("D:\homelab\screens\dashboard-{0}.png" -f (Get-Date -Format 'yyyyMMdd-HHmmss')),
    [int]$Width = 1600,
    [int]$Height = 1780
)
$ErrorActionPreference = 'Stop'

$browser = @(
    "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
    "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
    "$env:ProgramFiles\Google\Chrome\Application\chrome.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $browser) { throw 'Edge or Chrome not found' }

# Absolute times (yyyy-MM-ddTHH:mm:ss) -> epoch ms, which Grafana accepts in the URL
function ConvertTo-GrafanaTime([string]$t) {
    if ($t -like 'now*') { return $t }
    return [string]([DateTimeOffset](Get-Date $t)).ToUnixTimeMilliseconds()
}

$dir = Split-Path $Out
New-Item -ItemType Directory -Force $dir | Out-Null
$profileDir = Join-Path $dir '.browser-profile'
$url = "http://127.0.0.1:3000/d/mini-bank-lab?orgId=1&kiosk&from=$(ConvertTo-GrafanaTime $From)&to=$(ConvertTo-GrafanaTime $To)"

Start-Process $browser -Wait -ArgumentList @(
    '--headless=new', '--disable-gpu', '--hide-scrollbars',
    "--window-size=$Width,$Height",
    '--virtual-time-budget=25000',          # let panels finish loading
    "--screenshot=$Out",
    "--user-data-dir=$profileDir",
    "`"$url`""
)
Write-Host "saved $Out"
