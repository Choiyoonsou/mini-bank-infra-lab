#Requires -RunAsAdministrator
<#
.SYNOPSIS
  One-shot lab setup: preflight -> network -> VMs -> start the Ubuntu VMs.
  Log: D:\homelab\setup.log

  pve is created but NOT started here: install it after the Ubuntu VMs finish
  (they power off by themselves), so the laptop never needs all 7 GB at once.
#>
param(
    [string]$UbuntuIso  = 'D:\homelab\iso\ubuntu-24.04.5-live-server-amd64.iso',
    [string]$ProxmoxIso = 'D:\homelab\iso\proxmox-ve_9.3-1.iso'
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\config.ps1"
Start-Transcript -Path (Join-Path $Lab.Root 'setup.log') -Append | Out-Null
try {
    & "$PSScriptRoot\00-preflight.ps1"
    & "$PSScriptRoot\01-network.ps1"
    & "$PSScriptRoot\02-create-vms.ps1" -UbuntuIso $UbuntuIso -ProxmoxIso $ProxmoxIso

    $ubuntuVMs = $LabVMs | Where-Object { $_.Iso -eq 'Ubuntu' }
    $needGB = ($ubuntuVMs | ForEach-Object { $_.MemoryGB } | Measure-Object -Sum).Sum
    $freeGB = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB, 1)
    if ($freeGB -lt $needGB + 0.5) {
        Write-Host "Only $freeGB GB free; need about $($needGB + 0.5) GB. Close apps, then: Start-VM legacy-web, legacy-db" -ForegroundColor Yellow
    } else {
        foreach ($vm in $ubuntuVMs) {
            if ((Get-VM -Name $vm.Name).State -eq 'Off') { Start-VM -Name $vm.Name; Write-Host "[started] $($vm.Name)" -ForegroundColor Green }
        }
    }
    Write-Host 'SETUP-LAB-DONE'
} catch {
    Write-Host "SETUP-LAB-FAILED: $($_.Exception.Message)" -ForegroundColor Red
    throw
} finally {
    Stop-Transcript | Out-Null
}
