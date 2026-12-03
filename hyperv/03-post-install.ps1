#Requires -RunAsAdministrator
<#
.SYNOPSIS
  After an OS install finishes: eject the ISO and boot from the hard disk.
  Otherwise the Gen2 VM boots the installer again on the next restart.

.EXAMPLE
  .\03-post-install.ps1 -Name legacy-web, legacy-db
  .\03-post-install.ps1 -Name pve
#>
param(
    [Parameter(Mandatory = $true)][string[]]$Name
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\config.ps1"

foreach ($n in $Name) {
    $vm = Get-VM -Name $n
    if ($vm.State -ne 'Off') {
        Write-Host "[$n] state is $($vm.State); shut it down first (sudo poweroff inside the guest)." -ForegroundColor Yellow
        continue
    }
    Get-VMDvdDrive -VMName $n | Set-VMDvdDrive -Path $null
    $hdd = Get-VMHardDiskDrive -VMName $n | Select-Object -First 1
    Set-VMFirmware -VMName $n -FirstBootDevice $hdd

    # Back to the running-size memory from config.ps1 (installer needed more)
    $def = $LabVMs | Where-Object { $_.Name -eq $n }
    if ($def) { Set-VMMemory -VMName $n -StartupBytes ([int64]$def.MemoryGB * 1GB) }
    Write-Host "[$n] ISO ejected, first boot device = disk, memory $($def.MemoryGB) GB" -ForegroundColor Green
}
