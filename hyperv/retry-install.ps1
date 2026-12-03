#Requires -RunAsAdministrator
<#
.SYNOPSIS
  Restart a failed OS install without deleting the VM:
  power off -> swap in a rebuilt seed ISO (seed-<name>.iso.new, if present)
  -> set installer memory from config.ps1 -> boot from the installer ISO again -> open console.

.EXAMPLE
  .\retry-install.ps1 -Name legacy-web, legacy-db
#>
param(
    [Parameter(Mandatory = $true)][string[]]$Name
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\config.ps1"

foreach ($n in $Name) {
    $def = $LabVMs | Where-Object { $_.Name -eq $n }
    if (-not $def) { throw "$n is not defined in config.ps1" }

    if ((Get-VM -Name $n).State -ne 'Off') { Stop-VM -Name $n -TurnOff -Force }

    $seed = Join-Path $Lab.Root "iso\seed-$n.iso"
    if (Test-Path "$seed.new") {
        Move-Item -Force "$seed.new" $seed
        Write-Host "[$n] seed ISO replaced"
    }

    $memGB = if ($def.InstallMemoryGB) { $def.InstallMemoryGB } else { $def.MemoryGB }
    Set-VMMemory -VMName $n -StartupBytes ([int64]$memGB * 1GB)

    # Boot from the installer DVD (the one that is not the seed)
    $installer = Get-VMDvdDrive -VMName $n | Where-Object { $_.Path -and $_.Path -notlike '*seed-*' } | Select-Object -First 1
    if ($installer) { Set-VMFirmware -VMName $n -FirstBootDevice $installer }

    Start-VM -Name $n
    Start-Process vmconnect.exe -ArgumentList 'localhost', $n
    Write-Host "[$n] restarted installer with $memGB GB RAM" -ForegroundColor Green
}
